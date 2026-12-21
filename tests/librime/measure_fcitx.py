#!/usr/bin/env python3
"""Private Fcitx5 process, asynchronous ProcessKeyEvent to client candidate panel.

This measures delivery to an input client. It does not measure screen paint,
human speed or GTK key handling. Run run_gtk_fcitx.py separately for GTK.
Every deployment starts from a clean, verified package and no user history.
"""

import argparse
import json
import math
import os
import shutil
import statistics
import subprocess
import sys
import sysconfig
import time
from collections import defaultdict
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent / "quality"))
sys.path.insert(0, str(HERE.parents[1] / "installer/linux"))

from editing_effort import FIXTURE, exercise
from frontend import Controller, Gio, GLib, LiveCheck
from isolated_fcitx import private_bus
from paired_joint import package_info, require, sha

PROFILE = """[Groups/0]
Name=Default
Default Layout=us
DefaultIM=rime

[Groups/0/Items/0]
Name=keyboard-us
Layout=

[Groups/0/Items/1]
Name=rime
Layout=

[GroupOrder]
0=Default
"""
LONG = "nihcvegeuurufawojtdesuduhduikeyi"
KEYS = [
    ("short", "ni", "你"),
    ("short", "jqu", "就是"),
    ("mixed", "dnirx", "的你"),
    ("mixed", "jqunihc", "就是你好"),
    ("mixed", "nihcnzqu", "你好去"),
    ("long", LONG, "你好这个输入法我觉得速度还是可以"),
    ("stream", "nihcnzqu" * 16, None),
]


class Timer(LiveCheck):
    def __init__(self, controller, rounds, stream, start):
        super().__init__(controller)
        self.rounds, self.stream, self.start = rounds, stream, start
        self.sample = None
        self.phase = None
        self.preedit = ""
        self.ready_ns = None

    def receive(self, bus, sender, path, interface, member, args):
        stamp = time.monotonic_ns()
        super().receive(bus, sender, path, interface, member, args)
        if member == "UpdateFormattedPreedit":
            formatted, _ = args.unpack()
            value = "".join(s for s, _ in formatted)
            self.preedit = value.replace(" ", "")
        elif member == "UpdateClientSideUI" and self.phase and not self.sample:
            rows = args.unpack()[4]
            if rows:
                self.sample = stamp, [s for _, s in rows]

    def timed_key(self, kind, key, text):
        while self.loop.pending():
            self.loop.iteration(False)
        self.phase, self.sample = kind, None
        response = []

        def finish(bus, result):
            try:
                response.append(bus.call_finish(result).unpack()[0])
            except GLib.Error:
                response.append(False)

        data = GLib.Variant("(uuubu)", (key, 0, 0, False, 0))
        begin = time.monotonic_ns()
        self.controller.bus.call(
            self.owner,
            self.path,
            self.INTERFACE,
            "ProcessKeyEvent",
            data,
            None,
            Gio.DBusCallFlags.NO_AUTO_START,
            5000,
            None,
            finish,
        )
        end = begin + 5_000_000_000
        while time.monotonic_ns() < end:
            if response and self.sample:
                break
            if not self.loop.iteration(False):
                time.sleep(0.00005)
        self.phase = None
        self.call("ProcessKeyEvent", "(uuubu)", key, 0, 0, True, 0)
        while self.loop.pending():
            self.loop.iteration(False)
        require(
            response == [True] and self.sample,
            f"no handled menu for {kind}/{len(text)}",
        )
        require(not self.committed, f"early commit at {kind}/{len(text)}")
        require(
            self.preedit == text,
            f"preedit mismatch at {kind}/{len(text)}: {self.preedit}",
        )
        stamp, rows = self.sample
        require(0 < len(rows) <= 5, "unexpected menu size")
        self.stream.write(
            json.dumps(
                {
                    "case": kind,
                    "key": key,
                    "raw": text,
                    "preedit": self.preedit,
                    "menu": rows,
                    "ns": stamp - begin,
                },
                ensure_ascii=False,
            )
            + "\n"
        )

    def workload(self):
        for _ in range(self.rounds):
            for kind, keys, expected in KEYS:
                for pos, key in enumerate(keys, 1):
                    self.timed_key(kind, ord(key), keys[:pos])
                if expected is not None:
                    require(
                        self.first == expected,
                        f"wrong head at {kind}/{len(keys)}: {self.first}",
                    )
                if kind == "stream":
                    for pos in range(len(keys) - 1, 0, -1):
                        self.timed_key("backspace", 0xFF08, keys[:pos])
                if keys == "jqunihc":
                    # The same middle edit as the Mint/Xed regression.
                    for _ in range(4):
                        require(self.key(0xFF51), "cursor movement failed")
                    self.timed_key("middle", 0xFF08, "jqnihc")
                    self.timed_key("middle", ord("u"), keys)
                    require(self.key(0xFF57), "end failed")
                    require(self.first == expected, "middle edit changed the head")
                require(self.key(0xFF1B), "escape failed")
                require(not self.committed, "unexpected input commit")

    def accepts(self, keys, expected):
        match = super().accepts(keys, expected)
        if match and keys == "dnirx":
            self.ready_ns = time.monotonic_ns() - self.start
            self.workload()
        return match


class Editor(LiveCheck):
    """Separate client, invoked only after all the timings have been collected."""

    def __init__(self, controller, out):
        super().__init__(controller)
        self.out = out
        self.items, self.commits = [], []
        self.has_next = False
        self.preedit = ""
        self.report = None

    def receive(self, bus, sender, path, interface, member, args):
        super().receive(bus, sender, path, interface, member, args)
        if member == "UpdateFormattedPreedit":
            self.preedit = "".join(s for s, _ in args.unpack()[0]).replace(" ", "")
        elif member == "UpdateClientSideUI":
            values = args.unpack()
            self.items = [s for _, s in values[4]]
            self.has_next = values[-1]
        elif member in ("CommitString", "CommitStringWithCursor"):
            self.commits.append(args.unpack()[0])

    def accepts(self, keys, expected):
        match = super().accepts(keys, expected)
        if match and keys == "dnirx":
            self.report = exercise(self, self.out)
        return match


def private(args):
    out = args.output
    require(
        Path.home() == out / "home"
        and os.environ["XDG_DATA_HOME"] == str(out / "home/data")
        and "FCITX_ENABLE_SYNC_MODE" not in os.environ,
        "use the private launcher",
    )
    controller = Controller()
    require(not controller.running(), "unexpected existing Fcitx service")
    start = time.monotonic_ns()
    with (out / "fcitx.log").open("xb") as log:
        frontend = subprocess.Popen(
            [
                args.prefix / "bin/fcitx5",
                "--disable=all",
                "--enable=keyboard,rime,dbus,dbusfrontend,xcb,xim,classicui",
            ],
            stdout=log,
            stderr=log,
        )
        try:
            deadline = time.monotonic() + 30
            while not controller.running():
                require(
                    frontend.poll() is None and time.monotonic() < deadline,
                    "startup failed",
                )
                time.sleep(0.02)
            with (out / "events.jsonl").open("x") as stream:
                timer = Timer(controller, args.rounds, stream, start)
                timer.run()
            require(
                timer.ready_ns is not None, "mixed-code readiness was not confirmed"
            )
            stats = (
                (Path("/proc") / str(frontend.pid) / "status").read_text().splitlines()
            )
            peak = next(
                int(line.split()[1]) for line in stats if line.startswith("VmHWM:")
            )
            report = {"deploy_and_ready_ns": timer.ready_ns, "fcitx_peak_rss_kib": peak}
            editor = Editor(controller, out)
            editor.run()
            require(editor.report, "missing editing evidence")
            report["editing"] = editor.report
            (out / "process.json").write_text(json.dumps(report, indent=2) + "\n")
        finally:
            frontend.terminate()
            try:
                frontend.wait(timeout=15)
            except subprocess.TimeoutExpired:
                frontend.kill()
                frontend.wait()


def run_trial(source, info, out, prefix, rounds):
    home = out / "home"
    for name in ("config/fcitx5", "cache", "runtime", "data/fcitx5"):
        (home / name).mkdir(mode=0o700, parents=True)
    (home / "config/fcitx5/profile").write_text(PROFILE)
    rime = home / "data/fcitx5/rime"
    shutil.copytree(source, rime)
    require(package_info(rime) == info, "deployment copy changed")
    if info["historical"]:
        shutil.copyfile(
            HERE / "history/v210-fcitx-on.yaml", rime / "xhup_flow.custom.yaml"
        )
    lib = prefix / "lib" / sysconfig.get_config_var("MULTIARCH")
    environment = {
        "HOME": str(home),
        "LANG": "C.UTF-8",
        "PATH": f"{prefix}/bin:/usr/bin:/bin",
        "XDG_DATA_HOME": str(home / "data"),
        "XDG_CONFIG_HOME": str(home / "config"),
        "XDG_RUNTIME_DIR": str(home / "runtime"),
        "XDG_CACHE_HOME": str(home / "cache"),
        "LD_LIBRARY_PATH": str(lib),
        "FCITX_ADDON_DIRS": str(lib / "fcitx5"),
        "FCITX_DATA_DIRS": str(prefix / "share/fcitx5"),
        "XDG_DATA_DIRS": f"{prefix}/share:/usr/share",
    }
    with private_bus(out) as bus_config:
        subprocess.run(
            [
                prefix / "bin/xvfb-run",
                "-a",
                "dbus-run-session",
                "--config-file",
                bus_config,
                "--",
                sys.executable,
                HERE / "measure_fcitx.py",
                "--private",
                "--prefix",
                prefix,
                "--rounds",
                str(rounds),
                "--output",
                out,
            ],
            check=True,
            env=environment,
            cwd=out,
            timeout=480,
        )
    report = json.loads((out / "process.json").read_text())
    grouped = defaultdict(list)
    events = [json.loads(s) for s in (out / "events.jsonl").read_text().splitlines()]
    require(
        len(events) == rounds * (sum(len(k) for _, k, _ in KEYS) + 127 + 2),
        "incomplete frontend measurement",
    )
    for row in events:
        for name in (row["case"], "all"):
            grouped[name].append(row["ns"])
    report["latency_ms"] = {
        kind: [
            round(sorted(values)[math.ceil(q * len(values)) - 1] / 1e6, 4)
            for q in (0.5, 0.95, 0.99)
        ]
        for kind, values in grouped.items()
    }
    return report


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--prefix", type=Path, default=Path("/usr"))
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--rounds", type=int, default=3)
    parser.add_argument("--pairs", type=int, default=4)
    parser.add_argument("--private", action="store_true", help=argparse.SUPPRESS)
    parser.add_argument("--before", type=Path)
    parser.add_argument("--after", type=Path)
    args = parser.parse_args()
    if args.private:
        return private(args)
    require(
        args.before and args.after and 1 <= args.pairs <= 20 and 1 <= args.rounds <= 20,
        "two unpacked distributions and 1..20 pairs/rounds required",
    )
    out, prefix = args.output.resolve(), args.prefix.resolve()
    out.mkdir(mode=0o700)
    paths = {"before": args.before.resolve(), "after": args.after.resolve()}
    info = {key: package_info(p) for key, p in paths.items()}
    require(
        info["before"]["historical"] and not info["after"]["historical"],
        "wrong versions",
    )
    require(
        info["before"]["lexical_bodies"] == info["after"]["lexical_bodies"],
        "different data",
    )
    proof = {
        "packages": info,
        "historic_override": sha(HERE / "history/v210-fcitx-on.yaml"),
        "fcitx_sha256": sha(prefix / "bin/fcitx5"),
        "driver_sha256": sha(Path(__file__)),
        "effort_sha256": sha(HERE / "editing_effort.py"),
        "client_sha256": sha(HERE.parents[1] / "installer/linux/frontend.py"),
        "fixture_sha256": sha(FIXTURE),
        "pairs": args.pairs,
        "rounds": args.rounds,
        "scope": "Fcitx5 D-Bus dispatch to client panel",
    }
    (out / "identity.json").write_text(json.dumps(proof, indent=2) + "\n")
    reports = defaultdict(list)
    for i in range(args.pairs):
        for label in ("before", "after") if i % 2 == 0 else ("after", "before"):
            print(label, i, flush=True)
            reports[label].append(
                run_trial(
                    paths[label], info[label], out / f"{label}-{i}", prefix, args.rounds
                )
            )
    medians = {
        name: {
            key: [
                statistics.median(q)
                for q in zip(
                    *(trial["latency_ms"][key] for trial in trials), strict=True
                )
            ]
            for key in trials[0]["latency_ms"]
        }
        for name, trials in reports.items()
    }
    (out / "results.json").write_text(
        json.dumps({"trials": reports, "median_ms": medians}, indent=2) + "\n"
    )
    print(medians)


if __name__ == "__main__":
    main()
