"""Fixed Fcitx editing workload. Count presses, never infer human speed."""

import json
from collections import Counter
from pathlib import Path

BACKSPACE, LEFT, END, PAGE = 0xFF08, 0xFF51, 0xFF57, 0xFF56
PARTIAL = "就是你好"
FIXTURE = Path(__file__).with_name("shape-boundary-space.tsv")


def workload():
    for line in FIXTURE.read_text().splitlines():
        text, raw = line.split("\t")
        yield text, list(map(ord, raw)), False
    for text, raw in (
        ("的你", "dnirx"),
        ("你就是", "nirxjqu"),
        ("就是你好", "jqunihc"),
        ("规约", "gvyt"),
        ("鲑", "gvyt"),
    ):
        yield text, list(map(ord, raw)), False
    yield "进去", [*map(ord, "jbzq"), BACKSPACE, ord("q"), ord("u")], False
    yield (
        PARTIAL,
        [*map(ord, "jqunihc"), *([LEFT] * 4), BACKSPACE, ord("u"), END],
        False,
    )
    yield "就是你好的", list(map(ord, "jqunihcd")), True
    yield "就是拟好", list(map(ord, "jqunihc")), False


def exercise(client, output):
    """Use the private panel, including literal page, number and Space keys."""
    counts = Counter()
    presses = []

    def key(symbol, final=False):
        if client.commits:
            raise ValueError("unexpected commit before selection")
        presses.append(symbol)
        counts["keystrokes"] += 1
        if symbol == BACKSPACE:
            counts["backspaces"] += 1
        if symbol == PAGE:
            counts["page_keys"] += 1
        if ord("1") <= symbol <= ord("5"):
            counts["extra_selections"] += 1
        handled = client.call("ProcessKeyEvent", "(uuubu)", symbol, 0, 0, False, 0)[0]
        client.call("ProcessKeyEvent", "(uuubu)", symbol, 0, 0, True, 0)
        while client.loop.pending():
            client.loop.iteration(False)
        if not handled or (client.commits and not final):
            raise ValueError(
                f"unhandled key or unintended commit at press {len(presses)}"
            )

    def choose(text, partial=False):
        for page in range(52):
            for index, item in enumerate(client.items):
                if item.split(" ", 1)[0] == text:
                    symbol = (
                        ord(" ")
                        if page == index == 0 and not partial
                        else ord("1") + index
                    )
                    key(symbol, final=not partial)
                    return
            if not client.has_next or page == 51:
                break
            key(PAGE)
        raise ValueError(f"unreachable fixed target: {text}")

    with (output / "editing.jsonl").open("x") as stream:
        for wanted, keys, partial in workload():
            presses.clear()
            client.commits.clear()
            for k in keys:
                key(k)
            prefix_preedit = None
            if partial:
                choose(PARTIAL, partial=True)
                prefix_preedit = client.preedit
                if prefix_preedit not in (PARTIAL + "d", "d") or client.commits:
                    raise ValueError(
                        f"partial selection did not retain only d: {prefix_preedit}"
                    )
                key(ord("e"))
                key(ord(" "), final=True)
            else:
                choose(wanted)
            event = {
                "wanted": wanted,
                "keys": presses,
                "commits": client.commits,
                "prefix_preedit": prefix_preedit,
                "remaining": client.preedit,
            }
            stream.write(json.dumps(event, ensure_ascii=False) + "\n")
            if client.commits != [wanted] or client.preedit:
                raise ValueError(
                    f"incorrect commit, duplicate or live tail at {wanted}"
                )
            counts["characters"] += len(wanted)
            counts["cases"] += 1
    return {
        "counts": dict(counts),
        "per_100_characters": {
            name: round(100 * counts[name] / counts["characters"], 3)
            for name in ("extra_selections", "backspaces", "page_keys", "keystrokes")
        },
    }
