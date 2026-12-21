"""Per-login, private, crash-recoverable file transactions for XHUP Flow."""

import fcntl
import json
import os
import pwd
import shutil
import stat
import tempfile
from contextlib import contextmanager
from dataclasses import dataclass
from hashlib import sha256
from pathlib import Path

from config import Conflict, compose, get, merge_list, scalar, set_value

IM = "@im-config"
RESUME = "@after-login"
DEFAULT = "default.custom.yaml"
USER = "user.yaml"
CUSTOM = "xhup_flow.custom.yaml"


def digest(blob):
    return None if blob is None else sha256(blob).hexdigest()


def read(path):
    if path.is_symlink() or (path.exists() and not path.is_file()):
        raise Conflict("Expected a regular file at " + str(path))
    try:
        return path.read_bytes()
    except FileNotFoundError:
        return None


def durable(directory):
    fd = os.open(directory, os.O_RDONLY | os.O_DIRECTORY)
    try:
        os.fsync(fd)
    finally:
        os.close(fd)


def atomic(path, data):
    if data is None:
        if path.exists():
            path.unlink()
            durable(path.parent)
        return
    path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    with tempfile.NamedTemporaryFile(
        dir=path.parent, prefix=".xhup-", delete=False
    ) as out:
        temporary = Path(out.name)
        try:
            out.write(data)
            out.flush()
            os.fsync(out.fileno())
            os.replace(temporary, path)
            durable(path.parent)
        finally:
            temporary.unlink(missing_ok=True)


def encode(data):
    return (json.dumps(data, indent=2, sort_keys=True) + "\n").encode()


@dataclass(frozen=True)
class Paths:
    home: Path
    config: Path
    state: Path
    data: Path

    @classmethod
    def current(cls):
        uid = os.geteuid()
        home = Path(pwd.getpwuid(uid).pw_dir)
        if (
            not uid
            or uid != os.getuid()
            or home != Path.home()
            or home.stat().st_uid != uid
        ):
            raise Conflict("Open XHUP Flow Setup as the desktop user, without sudo.")

        def xdg(key, fallback):
            value = Path(os.environ.get(key, ""))
            return value if value.is_absolute() else home / fallback

        return cls(
            home,
            xdg("XDG_CONFIG_HOME", ".config"),
            xdg("XDG_STATE_HOME", ".local/state") / "xhup-flow",
            xdg("XDG_DATA_HOME", ".local/share") / "fcitx5/rime",
        )

    def path(self, name):
        root, relative = {
            IM: (self.home, ".xinputrc"),
            RESUME: (self.config, "autostart/xhup-flow-setup.desktop"),
        }.get(name, (self.data, name))
        if relative.startswith("/") or ".." in Path(relative).parts or not relative:
            raise Conflict("Invalid transaction path")
        current = root
        for part in Path(relative).parts:
            current = current / part
            if current.is_symlink():
                raise Conflict("Review a symbolic link at " + str(current))
        return current

    def contents(self, name):
        return read(self.path(name))

    @contextmanager
    def lock(self):
        self.state.mkdir(parents=True, mode=0o700, exist_ok=True)
        if (
            self.state.is_symlink()
            or self.state.stat().st_uid != os.geteuid()
            or stat.S_IMODE(self.state.stat().st_mode) & 0o077
        ):
            raise Conflict(
                "A private, user-owned setup directory is required at "
                + str(self.state)
            )
        with (self.state / "lock").open("a") as lock:
            try:
                fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
            except BlockingIOError:
                raise Conflict("Setup is already running.") from None
            yield

    def load(self, name):
        raw = read(self.state / name)
        return json.loads(raw) if raw else None

    def interrupted(self):
        return bool(self.load("pending") or self.load("restart"))

    def clear_workspace(self):
        """Only remove the exact private staging directory recorded under the lock."""
        marker = self.load("staging")
        if not marker:
            return
        name = marker["name"]
        if Path(name).name != name or not name.startswith("verify-"):
            raise Conflict("Invalid staging record at " + str(self.state))
        root = self.state / name
        try:
            info = root.lstat()
        except FileNotFoundError:
            pass
        else:
            if (
                stat.S_ISDIR(info.st_mode)
                and info.st_uid == os.geteuid()
                and info.st_dev == marker["device"]
                and info.st_ino == marker["inode"]
            ):
                shutil.rmtree(root)
        atomic(self.state / "staging", None)

    @contextmanager
    def workspace(self):
        self.clear_workspace()
        root = Path(tempfile.mkdtemp(prefix="verify-", dir=self.state))
        info = root.stat()
        marker = {"name": root.name, "device": info.st_dev, "inode": info.st_ino}
        atomic(self.state / "staging", encode(marker))
        try:
            yield root
        finally:
            self.clear_workspace()

    def snapshot(self, tx, entry):
        if entry["before"] is None:
            return None
        content = read(self.state / tx["id"] / str(entry["slot"]))
        if digest(content) != entry["before"]:
            raise Conflict("Backup is damaged. See " + str(self.state))
        return content

    def begin(self, changes, metadata):
        directory = Path(tempfile.mkdtemp(prefix="backup-", dir=self.state))
        tx = dict(metadata, id=directory.name, files={}, prior=self.load("current"))
        if IM in changes and tx.get("resume"):
            tx["login_change"] = directory.name
        for name, content in changes.items():
            before = self.contents(name)
            if before == content:
                continue
            slot = len(tx["files"])
            tx["files"][name] = {
                "slot": slot,
                "before": digest(before),
                "after": digest(content),
            }
            if before is not None:
                atomic(directory / str(slot), before)
        atomic(directory / "manifest", encode(tx))
        atomic(self.state / "pending", encode(tx))
        return tx

    def apply(self, tx, changes):
        for name, entry in tx["files"].items():
            if (
                digest(self.contents(name)) != entry["before"]
                or digest(changes[name]) != entry["after"]
            ):
                raise Conflict("File changed while installing. Review " + name)
            atomic(self.path(name), changes[name])

    def finish(self, tx):
        atomic(self.state / "current", encode(tx["id"]))
        atomic(self.state / "pending", None)

    def info(self, identity=None):
        identity = identity or self.load("current")
        if not identity:
            return {}
        if Path(identity).name != identity or not identity.startswith("backup-"):
            raise Conflict("Invalid transaction identity")
        info = self.load(identity + "/manifest")
        if not info or info.get("id") != identity:
            raise Conflict("Missing setup history at " + str(self.state))
        return info

    def inverse(self, tx):
        """Plan the entire restore before writing. Never overwrite a later edit."""
        changes = {}
        for name, entry in reversed(list(tx["files"].items())):
            current = self.contents(name)
            before = self.snapshot(tx, entry)
            if current == before:
                continue
            if digest(current) == entry["after"] or name.startswith("build/"):
                changes[name] = before
            elif name == USER:
                changes[name] = undo_user(before, current)
            elif (
                name == DEFAULT and tx["action"] == "install" and tx.get("added_schema")
            ):
                changes[name] = merge_list(
                    (current or b"").decode(), remove=True
                ).encode()
            else:
                raise Conflict(
                    "Later edits preserved. Review "
                    + name
                    + " and "
                    + str(self.state / tx["id"])
                )
        return changes

    def recover(self, frontend):
        pending = self.load("pending")
        if not pending:
            return False
        if pending["id"] != self.load("current"):
            changes = self.inverse(pending)
            for name, content in changes.items():
                atomic(self.path(name), content)
            frontend.restore(pending)
        atomic(self.state / "pending", None)
        return True


def undo_user(before, current):
    """Keep option changes and timestamps that Rime saved after installation."""
    old = compose((before or b"").decode())
    text = (current or b"").decode()
    selected = ["var", "previously_selected_schema"]
    for path in (
        selected,
        ["var", "option", "joint_decoder"],
        ["var", "joint_decoder"],
        ["option", "joint_decoder"],
    ):
        value = get(old, path)
        active = get(compose(text), path)
        if active is not None and (path != selected or scalar(active) != "xhup_flow"):
            continue
        replacement = None if value is None else json.dumps(scalar(value))
        text = set_value(text, path, replacement)
    return text.encode()
