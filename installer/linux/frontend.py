"""Fcitx5 integration via the current login's controller, never a system service."""

import os
import subprocess
import time

from config import Conflict
from gi.repository import Gio, GLib
from install import AFTER_LOGIN, invoke
from journal import IM, RESUME, digest

NAME = "org.fcitx.Fcitx5"
CONTROLLER = "org.fcitx.Fcitx.Controller1"


class Controller:
    def __init__(self, focus=None):
        self.focus = focus
        self.bus = Gio.bus_get_sync(Gio.BusType.SESSION, None)
        self.restart = False
        self.login = False
        self.login_reverted = False

    def running(self):
        return self.bus.call_sync(
            "org.freedesktop.DBus",
            "/org/freedesktop/DBus",
            "org.freedesktop.DBus",
            "NameHasOwner",
            GLib.Variant("(s)", (NAME,)),
            None,
            Gio.DBusCallFlags.NONE,
            5000,
            None,
        ).unpack()[0]

    def call(self, method, signature=None, *values):
        params = GLib.Variant(signature, values) if signature else None
        return self.bus.call_sync(
            NAME,
            "/controller",
            CONTROLLER,
            method,
            params,
            None,
            Gio.DBusCallFlags.NO_AUTO_START,
            30000,
            None,
        ).unpack()

    def wait(self, condition):
        limit = time.monotonic() + 30
        while time.monotonic() < limit:
            try:
                if condition():
                    return
            except GLib.Error:
                pass
            time.sleep(0.1)
        raise Conflict(
            "Fcitx5 did not respond. Sign in again and reopen XHUP Flow Setup."
        )

    def needs_login(self):
        return (
            not self.running()
            or os.environ.get("GTK_IM_MODULE") not in ("fcitx", "fcitx5")
            or os.environ.get("XMODIFIERS") not in ("@im=fcitx", "@im=fcitx5")
        )

    def prepare(self, paths, previous, plan, root):
        meta = plan.metadata
        if IM in plan.files:
            self.login_reverted = True
        if meta["action"] == "install" and self.needs_login():
            current = paths.contents(IM)
            configured = subprocess.check_output(
                ["im-config", "-m"], text=True
            ).splitlines()
            if current and (
                len(configured) < 2 or configured[1] in ("custom", "missing")
            ):
                raise Conflict(
                    "A custom input session was preserved. Select Fcitx5 in Input Method first."
                )
            if not current or configured[1] != "fcitx5":
                invoke(["im-config", "-n", "fcitx5"], root)
                plan.files[IM] = (root / ".xinputrc").read_bytes()
                if b"run_im fcitx5" not in plan.files[IM]:
                    raise Conflict(
                        "Cannot configure Fcitx5. Select it in Input Method and sign in again."
                    )
                plan.observed[IM] = digest(current)
            if paths.contents(RESUME) not in (None, AFTER_LOGIN):
                raise Conflict(
                    "Another login action already uses xhup-flow-setup.desktop"
                )
            plan.files[RESUME] = AFTER_LOGIN
            meta["resume"] = True
            self.login = True
        elif meta["action"] == "install" and paths.contents(RESUME) == AFTER_LOGIN:
            plan.files[RESUME] = None
        if not self.running():
            return
        if not self.call("CanRestart")[0]:
            raise Conflict(
                "Fcitx5 cannot restart this session. Reopen Setup from a Cinnamon X11 login."
            )
        if not self.login and meta.get("installed"):
            if not any(i[0] == "rime" for i in self.call("AvailableInputMethods")[0]):
                raise Conflict("Enable the Rime add-on in Fcitx5 and retry.")
            group = self.call("CurrentInputMethodGroup")[0]
        else:
            group = previous.get("group_added")
        if not group or group not in self.call("InputMethodGroups")[0]:
            return
        layout, items = self.call("InputMethodGroupInfo", "(s)", group)
        original = [list(item) for item in items]
        updated = list(original)
        if (
            meta.get("installed")
            and not self.login
            and not any(name == "rime" for name, _ in items)
        ):
            updated.append(["rime", ""])
            meta["group_added"] = group
        elif (
            not meta.get("installed")
            and group == previous.get("group_added")
            and ["rime", ""] in updated
            and len(updated) > 1
        ):
            updated.remove(["rime", ""])
        meta["group"] = {
            "name": group,
            "layout": layout,
            "original": original,
            "updated": updated,
            "active": self.call("CurrentInputMethod")[0],
        }

    def stop(self):
        if self.running():
            self.restart = True
            self.call("Exit")
            self.wait(lambda: not self.running())

    def start(self):
        if self.restart and not self.running():
            subprocess.run(
                ["fcitx5", "-d"],
                check=True,
                timeout=15,
                stdin=subprocess.DEVNULL,
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
            )
            self.wait(
                lambda: self.running() and self.call("CurrentInputMethodGroup")[0]
            )

    def update(self, info, undo):
        if not info or not self.running():
            return
        group = info["name"]
        expected, wanted = info["original"], info["updated"]
        if undo:
            expected, wanted = wanted, expected
        layout, items = self.call("InputMethodGroupInfo", "(s)", group)
        current = [list(item) for item in items]
        if layout != info["layout"] or current not in (expected, wanted):
            raise Conflict(
                "The Fcitx5 group changed. Review it in Input Method Configuration."
            )
        if current != wanted:
            self.call(
                "SetInputMethodGroupInfo",
                "(ssa(ss))",
                group,
                layout,
                list(map(tuple, wanted)),
            )
            if self.call("InputMethodGroupInfo", "(s)", group) != (
                layout,
                list(map(tuple, wanted)),
            ):
                raise Conflict("Fcitx5 did not save the input method group.")
        if undo and info.get("active"):
            self.call("SetCurrentIM", "(s)", info["active"])

    def apply(self, meta):
        self.update(meta.get("group"), False)
        if not meta.get("installed") or self.login or not self.running():
            return
        if self.focus:
            GLib.idle_add(self.focus)
        group = self.call("CurrentInputMethodGroup")[0]

        def activate():
            # State 0 means the desktop currently has no focused input
            # context. A foreground application can take focus during setup.
            # In that case verify the saved method in this exact group.
            self.call("SetCurrentIM", "(s)", "rime")
            self.call("Activate")
            if self.call("CurrentInputMethod")[0] == "rime":
                return True
            if self.call("State")[0] == 0:
                saved = self.call("FullInputMethodGroupInfo", "(s)", group)
                return saved[1] == "rime" and any(
                    item[0] == "rime" for item in saved[4]
                )
            return False

        self.wait(activate)

    def restore(self, tx):
        self.start()
        self.update(tx.get("group"), True)
