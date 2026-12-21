"""Fcitx5 integration via the current login's controller, never a system service."""

import os
import select
import subprocess
import time

from config import Conflict
from gi.repository import Gio, GLib
from install import AFTER_LOGIN, invoke
from journal import IM, RESUME, digest

NAME = "org.fcitx.Fcitx5"
CONTROLLER = "org.fcitx.Fcitx.Controller1"


class LiveCheck:
    """A private Fcitx5 client with its own input panel and no text widget."""

    INTERFACE = "org.fcitx.Fcitx.InputContext1"
    # Fcitx5 CapabilityFlag values from fcitx-utils/capabilityflags.h.
    FLAGS = (
        (1 << 1) | (1 << 4) | (1 << 39)
    )  # Preedit, FormattedPreedit, ClientSideInputPanel

    def __init__(self, controller):
        self.controller = controller
        self.loop = GLib.MainContext.new()
        self.owner = controller.connection("GetNameOwner")
        self.path = None
        self.first = ""
        self.committed = False

    def call(self, method, signature=None, *args):
        return self.controller.bus.call_sync(
            self.owner,
            self.path,
            self.INTERFACE,
            method,
            GLib.Variant(signature, args) if signature else None,
            None,
            Gio.DBusCallFlags.NO_AUTO_START,
            10000,
            None,
        ).unpack()

    def receive(self, _bus, _sender, _path, _interface, member, args):
        if member == "UpdateClientSideUI":
            rows = args.unpack()[4]
            self.first = rows[0][1].split(" ", 1)[0] if rows else ""
        elif member in ("CommitString", "CommitStringWithCursor"):
            self.committed = True

    def key(self, symbol):
        handled = self.call("ProcessKeyEvent", "(uuubu)", symbol, 0, 0, False, 0)[0]
        self.call("ProcessKeyEvent", "(uuubu)", symbol, 0, 0, True, 0)
        while self.loop.pending():
            self.loop.iteration(False)
        if self.committed:
            raise Conflict(
                "Unexpected commit during setup. Check the Rime configuration."
            )
        return handled

    def accepts(self, keys, expected):
        self.first = ""
        for char in keys:
            if not self.key(ord(char)):
                self.key(0xFF1B)
                return False
        end = time.monotonic() + 0.4
        while self.first != expected and time.monotonic() < end:
            self.loop.iteration(False)
            time.sleep(0.01)
        match = self.first == expected
        # Never press Space, select a candidate or train a test choice.
        return self.key(0xFF1B) and match

    def run(self):
        bus = self.controller.bus
        self.loop.push_thread_default()
        subscription = None
        try:
            # A distinct headless focus group keeps keys and panel updates
            # entirely inside this client. Do not observe desktop key events.
            attributes = [("program", "xhup-flow-setup"), ("display", "xhup-setup:")]
            self.path = bus.call_sync(
                self.owner,
                "/org/freedesktop/portal/inputmethod",
                "org.fcitx.Fcitx.InputMethod1",
                "CreateInputContext",
                GLib.Variant("(a(ss))", (attributes,)),
                None,
                Gio.DBusCallFlags.NO_AUTO_START,
                10000,
                None,
            ).unpack()[0]
            subscription = bus.signal_subscribe(
                self.owner,
                self.INTERFACE,
                None,
                self.path,
                None,
                Gio.DBusSignalFlags.NONE,
                self.receive,
            )
            self.call("SetCapability", "(t)", self.FLAGS)
            self.call("FocusIn")
            self.controller.call("SetCurrentIM", "(s)", "rime")
            self.controller.call("Activate")
            # The first activation can start Rime maintenance after the
            # controller has already reported rime as its current method.
            deadline = time.monotonic() + 180
            while time.monotonic() < deadline:
                if self.accepts("q", "去"):
                    if self.accepts("dnirx", "的你"):
                        return
                    break
                time.sleep(0.35)
            raise Conflict(
                "Rime did not return the XHUP Flow menu. Select XHUP Flow in Rime, "
                "check the Lua plugin and retry Setup."
            )
        finally:
            if subscription is not None:
                bus.signal_unsubscribe(subscription)
            try:
                if self.path:
                    self.call("FocusOut")
                    self.call("DestroyIC")
            finally:
                self.loop.pop_thread_default()


class Controller:
    def __init__(self):
        self.bus = Gio.bus_get_sync(Gio.BusType.SESSION, None)
        self.restart = False
        self.login = False
        self.login_reverted = False

    def connection(self, method, name=NAME):
        return self.bus.call_sync(
            "org.freedesktop.DBus",
            "/org/freedesktop/DBus",
            "org.freedesktop.DBus",
            method,
            GLib.Variant("(s)", (name,)),
            None,
            Gio.DBusCallFlags.NONE,
            5000,
            None,
        ).unpack()[0]

    def running(self):
        return self.connection("NameHasOwner")

    def call(self, method, signature=None, *values, destination=NAME):
        params = GLib.Variant(signature, values) if signature else None
        return self.bus.call_sync(
            destination,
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
        if not self.running():
            return
        owner = self.connection("GetNameOwner")
        if self.connection("GetConnectionUnixUser", owner) != os.getuid():
            raise Conflict("Start Setup in your own Fcitx5 desktop session.")
        pid = self.connection("GetConnectionUnixProcessID", owner)
        # The D-Bus name can vanish before Rime has finished writing its
        # backups. Pin this exact process and wait before touching any files.
        handle = os.pidfd_open(pid)
        try:
            watcher = select.poll()
            watcher.register(handle, select.POLLIN)
            self.restart = True
            try:
                self.call("Exit", destination=owner)
            except GLib.Error:
                if self.connection("NameHasOwner", owner):
                    raise
            if not watcher.poll(90000):
                raise Conflict(
                    "Fcitx5 is still closing. Sign in again before retrying Setup."
                )
            if self.running():
                raise Conflict(
                    "Another Fcitx5 session started. Finish typing and reopen Setup."
                )
        finally:
            os.close(handle)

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
        if not meta.get("installed") or self.login:
            return
        if not self.running():
            raise Conflict("Fcitx5 stopped. Sign in again and retry Setup.")
        if meta.get("action") == "install":
            LiveCheck(self).run()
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

    def activate_preview(self):
        # Per-window input state can be reset when GTK creates a new context.
        # Only the setup entry requests this activation, after gaining focus.
        # Never block the GTK main loop on a D-Bus request.
        self.bus.call(
            NAME,
            "/controller",
            CONTROLLER,
            "Activate",
            None,
            None,
            Gio.DBusCallFlags.NO_AUTO_START,
            2000,
            None,
            None,
        )

    def restore(self, tx):
        self.start()
        self.update(tx.get("group"), True)
