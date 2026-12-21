"""Stage a verified Rime runtime and commit it only to the signed-in account."""

import json
import subprocess
from dataclasses import dataclass
from pathlib import Path

import yaml
from config import (
    OLD_IDS,
    SCHEME,
    SWITCHES,
    Conflict,
    compose,
    get,
    merge_list,
    migrate,
    scalar,
    select,
    set_value,
)
from journal import CUSTOM, DEFAULT, IM, RESUME, USER, atomic, digest, read

LIB = Path("/usr/lib/xhup-flow")
PAYLOAD = Path("/usr/share/xhup-flow/ime")
SHARED = Path("/usr/share/rime-data")
SCHEMA = "xhup_flow.schema.yaml"
BUILD_DEFAULT = "build/default.yaml"
MENU_SOURCES = (
    "default.yaml",
    "key_bindings.yaml",
    "key_bindings.custom.yaml",
    "punctuation.yaml",
    "punctuation.custom.yaml",
)
AFTER_LOGIN = b"""[Desktop Entry]
Type=Application
Name=XHUP Flow Setup
Exec=/usr/bin/xhup-flow-setup --resume
TryExec=/usr/bin/xhup-flow-setup
X-GNOME-Autostart-enabled=true
"""


def invoke(command, root):
    """No desktop session, plugin overrides, private dictionaries or input logs."""
    try:
        return subprocess.run(
            command,
            cwd=root,
            check=True,
            timeout=240,
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
            env={
                "PATH": "/usr/bin:/bin",
                "LANG": "C.UTF-8",
                "HOME": str(root),
                "TMPDIR": str(root),
            },
        ).stdout
    except (OSError, subprocess.SubprocessError):
        raise Conflict(
            "Cannot deploy or verify joint decoding. Check librime-plugin-lua, "
            "Rime data and custom patches, then repair or roll back."
        ) from None


def managed(name):
    return name.startswith(("lua/xhup_flow/", "xhup_flow"))


def verify_release():
    release = json.loads((LIB / "release.json").read_bytes())
    for name, checksum in release["files"].items():
        if digest(read(PAYLOAD / name)) != checksum:
            raise Conflict(
                "Damaged XHUP Flow files. Reinstall the input method package."
            )
    for name, checksum in release["tools"].items():
        if digest(read(LIB / name)) != checksum:
            raise Conflict(
                "Damaged XHUP Flow setup. Reinstall the input method package."
            )
    return release


def owned(paths, previous, installed):
    """Recognize published bytes, never adopt a user-modified runtime."""
    known = json.loads((LIB / "legacy.json").read_bytes())
    prior = previous.get("owned", {})
    recognized = {name: {checksum} for name, checksum in prior.items()}
    for version in known.values():
        for name, checksum in version["files"].items():
            recognized.setdefault(name, set()).add(checksum)
    for name, checksum in installed.items():
        recognized.setdefault(name, set()).add(checksum)
    obsolete = {}
    for name, checksums in recognized.items():
        existing = paths.contents(name)
        if existing is None:
            continue
        if digest(existing) not in checksums:
            if name not in installed and name not in prior:
                continue
            raise Conflict(
                "Local changes preserved. Back up or move the edited file " + name
            )
        if name not in installed:
            obsolete[name] = None
    return obsolete


def decoded(blob):
    return (blob or b"").decode("utf-8")


def parse_config(blob):
    try:
        return yaml.safe_load(blob) or {}
    except yaml.YAMLError:
        raise Conflict("Invalid Rime configuration. Review custom patches.") from None


def compile_menu(root, paths, menu):
    for item in MENU_SOURCES:
        original = paths.contents(item)
        if original is not None:
            atomic(root / item, original)
    atomic(root / DEFAULT, menu)
    atomic(root / BUILD_DEFAULT, None)
    invoke([LIB / "deploy-menu", root, SHARED], root)
    data = read(root / BUILD_DEFAULT)
    if not data:
        raise Conflict("The default menu could not be compiled")
    return data


def schemas(menu):
    return [row.get("schema") for row in parse_config(menu).get("schema_list", [])]


def check_engine(root):
    source = parse_config((PAYLOAD / SCHEMA).read_bytes())
    compiled = parse_config((root / "build" / SCHEMA).read_bytes())
    if (
        compiled.get("engine") != source["engine"]
        or [item.get("name") for item in compiled.get("switches", [])] != list(SWITCHES)
        or any(
            compiled.get(key) != source[key]
            for key in ("translator", "flow_lookup", "flow_aliases", "flow_readonly")
        )
    ):
        raise Conflict("Incompatible engine overrides. Review xhup_flow.custom.yaml.")
    for key, value in source["flow"].items():
        if (
            key not in ("learning_max_updates", "enable_user_dict")
            and compiled["flow"].get(key) != value
        ):
            raise Conflict(
                "Incompatible dictionary or learning overrides. Review xhup_flow.custom.yaml."
            )


def probe(root):
    output = invoke(
        [LIB / "probe", root, SHARED, LIB / "shape-boundary-space.tsv"], root
    )
    if not output.startswith(b"learning="):
        raise Conflict("Missing live joint decoding proof. Repair the package.")
    return output.strip().split(b"=", 1)[1].decode()


@dataclass
class Plan:
    files: dict
    metadata: dict
    observed: dict
    learning: str = ""


def resume_install(paths, previous, release, inventory, root):
    """Reuse only the exact deployment just verified before signing out."""
    if not (
        previous.get("resume")
        and previous.get("action") == "install"
        and previous.get("revision") == release["revision"]
        and previous.get("owned") == inventory
        and paths.contents(RESUME) == AFTER_LOGIN
    ):
        return None
    verified = previous.get("verified_files", {})
    required = {
        DEFAULT,
        CUSTOM,
        *MENU_SOURCES,
        *inventory,
        BUILD_DEFAULT,
        *previous.get("compiled", ()),
    }
    if (
        not previous.get("compiled")
        or set(verified) != required
        or not all(
            name.startswith("build/xhup_flow") and len(Path(name).parts) == 2
            for name in previous["compiled"]
        )
    ):
        return None
    # Do not open, copy or train the user's database. Only immutable files and
    # the schema configuration are needed for the private deployment probe.
    snapshot = {}
    for name in required:
        blob = paths.contents(name)
        if digest(blob) != verified[name]:
            return None
        if name in inventory and verified[name] != inventory[name]:
            return None
        snapshot[name] = blob
    for name, blob in snapshot.items():
        atomic(root / name, blob)
    snapshot.clear()
    check_engine(root)
    learning = probe(root)
    meta = {
        key: previous.get(key)
        for key in (
            "action",
            "installed",
            "owned",
            "compiled",
            "added_schema",
            "revision",
            "version",
            "group_added",
            "login_change",
            "verified_files",
        )
    }
    meta["resume_of"] = previous["id"]
    return Plan({}, meta, dict(verified), learning)


def schema_for_migration(paths, previous, custom):
    """Identify positional edits retained across removal without guessing a layout."""
    current = paths.contents(SCHEMA)
    if current is not None:
        return decoded(current)
    if previous.get("removal"):
        previous = paths.info(previous["removal"])
    if previous.get("action") == "remove" and previous.get("prior"):
        removed = previous["files"].get(SCHEMA)
        verified = paths.info(previous["prior"]).get("verified_files", {})
        if (
            removed
            and removed["after"] is None
            and removed["before"] == verified.get(SCHEMA)
            and digest(custom) == verified.get(CUSTOM)
        ):
            return decoded(paths.snapshot(previous, removed))
    return ""


def stage_install(paths, previous, root):
    release = verify_release()
    inventory = {k: v for k, v in release["files"].items() if managed(k)}
    resumed = resume_install(paths, previous, release, inventory, root)
    if resumed:
        return resumed
    files = owned(paths, previous, inventory)
    watched = (DEFAULT, CUSTOM, SCHEMA, *MENU_SOURCES, *inventory.keys(), *files.keys())
    observed = {key: digest(paths.contents(key)) for key in watched}
    existing = paths.contents(DEFAULT)
    custom = paths.contents(CUSTOM)
    if custom is not None:
        try:
            old_schema = schema_for_migration(paths, previous, custom)
            files[CUSTOM] = migrate(decoded(custom), old_schema).encode()
        except Conflict as exc:
            raise Conflict(CUSTOM + " - " + str(exc)) from None
    menu = merge_list(decoded(existing)).encode()
    for name in [*inventory, DEFAULT]:
        atomic(root / name, (PAYLOAD / name).read_bytes())
    invoke(["rime_deployer", "--build", root, SHARED, root / "build"], root)
    check_engine(root)
    learning = probe(root)
    # Only the first phase sees the package's exclusive menu. Merge the user's
    # menu separately and verify the final schema in the same disposable home.
    prior_list = schemas(compile_menu(root, paths, existing))
    files[DEFAULT] = menu
    files[BUILD_DEFAULT] = compile_menu(root, paths, menu)
    current_list = schemas(files[BUILD_DEFAULT])
    other = [s for s in prior_list if s != SCHEME and s not in OLD_IDS]
    if (
        current_list.count(SCHEME) != 1
        or set(current_list) & OLD_IDS
        or [s for s in current_list if s != SCHEME] != other
    ):
        raise Conflict(
            "Review default.custom.yaml. The merged list must keep all other schemes."
        )
    atomic(root / CUSTOM, files.get(CUSTOM))
    invoke(
        ["rime_deployer", "--compile", root / SCHEMA, root, SHARED, root / "build"],
        root,
    )
    check_engine(root)
    learning = probe(root)
    for output in (root / "build").glob("xhup_flow*"):
        if output.is_file():
            files["build/" + output.name] = output.read_bytes()
    for name, checksum in inventory.items():
        files[name] = (root / name).read_bytes()
        if digest(files[name]) != checksum:
            raise Conflict("Staged runtime changed during qualification")
    metadata = {
        "action": "install",
        "installed": True,
        "owned": inventory,
        "compiled": sorted(k for k in files if k.startswith("build/xhup_flow")),
        "added_schema": SCHEME not in prior_list and not set(prior_list) & OLD_IDS,
        "revision": release["revision"],
        "version": release["version"],
        "group_added": previous.get("group_added"),
        "login_change": previous.get("login_change"),
    }
    verified = {
        DEFAULT,
        CUSTOM,
        *MENU_SOURCES,
        *inventory,
        BUILD_DEFAULT,
        *metadata["compiled"],
    }
    metadata["verified_files"] = {
        name: digest(files[name]) if name in files else observed[name]
        for name in verified
    }
    return Plan(files, metadata, observed, learning)


def remove_selection(blob):
    text = decoded(blob)
    path = ["var", "previously_selected_schema"]
    active = get(compose(text), path)
    if active and scalar(active) in OLD_IDS | {SCHEME}:
        return set_value(text, path, None).encode()
    return blob


def stage_uninstall(paths, previous, root):
    if not previous.get("installed"):
        raise Conflict("No per-user installation is registered.")
    files = {}
    for name, checksum in previous.get("owned", {}).items():
        if digest(paths.contents(name)) == checksum:
            files[name] = None
    for name in previous["compiled"]:
        files[name] = None
    existing = paths.contents(DEFAULT)
    menu = merge_list(decoded(existing), remove=True).encode() if existing else None
    files[DEFAULT] = menu
    files[BUILD_DEFAULT] = compile_menu(root, paths, menu)
    if SCHEME in schemas(files[BUILD_DEFAULT]):
        raise Conflict("The custom schema list still refers to XHUP Flow.")
    undo_login(paths, previous, files)
    return Plan(
        files,
        {"action": "remove", "installed": False},
        {k: digest(paths.contents(k)) for k in files},
    )


def undo_login(paths, previous, files):
    if paths.contents(RESUME) == AFTER_LOGIN:
        files[RESUME] = None
    change = previous.get("login_change")
    if change:
        tx = paths.info(change)
        entry = tx["files"][IM]
        if digest(paths.contents(IM)) == entry["after"]:
            files[IM] = paths.snapshot(tx, entry)


def stage_rollback(paths, previous):
    if not previous:
        raise Conflict("There is no backup to restore.")
    if previous.get("resume_of") == previous.get("prior") and previous.get("prior"):
        # Signing back in completes the same installation. A single rollback
        # restores the account from before the first step, including im-config.
        previous = paths.info(previous["prior"])
    prior = paths.info(previous["prior"]) if previous.get("prior") else {}
    meta = {k: v for k, v in prior.items() if k not in ("id", "files", "prior")}
    if prior.get("action") == "remove":
        meta["removal"] = prior["id"]
    meta.update(action="rollback", installed=prior.get("installed", False))
    changes = paths.inverse(previous)
    return Plan(changes, meta, {k: digest(paths.contents(k)) for k in changes})


def verify_installed(paths, plan, root):
    """Read back installed bytes. Exercise copies, never open a live userdb."""
    for name, expected in plan.files.items():
        if paths.contents(name) != expected:
            raise Conflict("Read-back failed at " + name)
        if expected is not None and (managed(name) or name.startswith("build/")):
            atomic(root / name, paths.contents(name))
    check_engine(root)
    if probe(root) != plan.learning:
        raise Conflict("Installed learning capability changed during setup.")


def transaction(paths, frontend, plan, root):
    meta = plan.metadata
    action = meta["action"]
    # The frontend must exit before we can snapshot its final user.yaml.
    # Persist its previous state before the gap preceding the file journal.
    if frontend.running():
        atomic(paths.state / "restart", b"1")
    frontend.stop()
    try:
        if action == "install":
            plan.files[USER] = select(decoded(paths.contents(USER))).encode()
        elif action == "remove":
            plan.files[USER] = remove_selection(paths.contents(USER))
        if any(
            digest(paths.contents(name)) != before
            for name, before in plan.observed.items()
        ):
            raise Conflict(
                "The Rime profile changed during setup. Finish editing and retry."
            )
        tx = paths.begin(plan.files, meta)
        paths.apply(tx, plan.files)
        if action == "install":
            verify_installed(paths, plan, root)
        frontend.start()
        frontend.apply(meta)
        paths.finish(tx)
    except Exception:
        frontend.stop()
        paths.recover(frontend)
        raise
    finally:
        frontend.start()
        atomic(paths.state / "restart", None)


def run(paths, frontend, action):
    with paths.lock():
        if paths.interrupted():
            pending = paths.load("pending")
            if pending:
                frontend.stop()
            if paths.load("restart") or (pending and pending.get("group")):
                frontend.restart = True
            try:
                paths.recover(frontend)
            finally:
                frontend.start()
            atomic(paths.state / "restart", None)
            paths.clear_workspace()
            return "recovered"
        previous = paths.info()
        with paths.workspace() as root:
            if action == "install":
                plan = stage_install(paths, previous, root)
            elif action == "rollback":
                plan = stage_rollback(paths, previous)
            elif action == "remove":
                plan = stage_uninstall(paths, previous, root)
            else:
                raise Conflict("Unknown setup action")
            frontend.prepare(paths, previous, plan, root)
            transaction(paths, frontend, plan, root)
            return plan.learning if action == "install" else action
