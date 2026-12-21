#!/usr/bin/env python3
"""Deterministic complete native-audit partitions and fail-closed CI receipts.

No sampling: every non-comment row goes to exactly one partition. Receipts are
CI completion records, not signatures or proof against a compromised runner.
The collector independently reconstructs every partition from original inputs.
"""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess

KINDS = ("static", "extended", "open")
BANNERS = (
    "PASS native audit: complete supplied static manifest before/after learning, composition/learning/restart",
    "PASS complete supplied extended reachability manifest",
    "PASS complete supplied open-composition sample manifest",
    "PASS CLI learning management",
)


def digest(path):
    h = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            h.update(block)
    return h.hexdigest()


def identity(root):
    package = root / "package"
    files = {}
    for path in sorted(package.rglob("*")):
        if path.is_symlink():
            raise ValueError("package symlink")
        if path.is_file():
            files[path.relative_to(package).as_posix()] = digest(path)
    if not files or not (package / "xhup_flow.schema.yaml").is_file():
        raise ValueError("missing generated package")
    return {"package": files, "cli": digest(root / "xhup-cli"),
            "lua_plugin": digest(root / "librime-lua.so")}


def partitions(root, count, write=False):
    if not 1 <= count <= 64:
        raise ValueError("partition count must be 1..64")
    result = {}
    for kind in KINDS:
        source = root / f"{kind}.manifest"
        hashes = [hashlib.sha256() for _ in range(count)]
        rows = [0] * count
        outputs = []
        try:
            if write:
                for index in range(count):
                    directory = root / "parts" / str(index)
                    directory.mkdir(parents=True, exist_ok=True)
                    outputs.append((directory / f"{kind}.manifest").open("xb"))
            with source.open("rb") as stream:
                for line in stream:
                    if line.startswith(b"#"):
                        continue
                    if (not line.endswith(b"\n") or b"\0" in line
                            or b"\r" in line or b"\t" not in line):
                        raise ValueError(f"invalid {kind} row")
                    code, text = line[:-1].split(b"\t", 1)
                    if not re.fullmatch(b"[a-z]+", code) or not text:
                        raise ValueError(f"invalid {kind} code/text")
                    text.decode("utf-8")
                    index = sum(rows) % count
                    hashes[index].update(line)
                    rows[index] += 1
                    if write:
                        outputs[index].write(line)
        finally:
            for stream in outputs:
                stream.close()
        if not all(rows):
            raise ValueError(f"empty {kind} partition")
        result[kind] = {
            "sha256": digest(source), "rows": sum(rows),
            "parts": [{"sha256": h.hexdigest(), "rows": n}
                      for h, n in zip(hashes, rows)],
        }
    return result


def expected_plan(root, count, revision, run):
    if not re.fullmatch(r"[0-9a-f]{40}", revision) or not run:
        raise ValueError("full source revision and run identity required")
    return {"version": 1, "revision": revision, "run": run, "count": count,
            "inputs": partitions(root, count), **identity(root)}


def validate(root, revision, run):
    plan = json.loads((root / "plan.json").read_text())
    expected = expected_plan(root, plan["count"], revision, run)
    if plan != expected:
        raise ValueError("plan/input/source/run identity mismatch")
    for kind in KINDS:
        for i, part in enumerate(plan["inputs"][kind]["parts"]):
            path = root / "parts" / str(i) / f"{kind}.manifest"
            if digest(path) != part["sha256"]:
                raise ValueError("partition bytes mismatch")
    return plan


def write_json(path, value):
    # Refuse stale output reuse (including receipts from an earlier attempt).
    with path.open("x") as stream:
        json.dump(value, stream, indent=2, sort_keys=True)
        stream.write("\n")


PHASES = ("clean", "learned", "selected")
EXPECTED = {"static": 141138, "extended": 1301434, "open": 1000}
STATIC = re.compile(
    r"STATIC (clean|learned|selected) codes=(\d+) mappings=(\d+) protected=(\d+)"
    r" lost=0 violations=0 duplicates=0 changed=(\d+)"
)
REACH = re.compile(
    r"REACH (open|extended) rows=(\d+) missing=0 duplicates=0 early=0 seconds=[0-9]+\.[0-9]+"
)


def verified_results(root, index, lines, coverage):
    """Reconcile the C runner's measured totals with the actual partition."""
    manifest = (root / "parts" / str(index) / "static.manifest").read_text()
    original = [line.split("\t", 1) for line in manifest.splitlines()]
    mappings = sum(1 + text.count("|") for _, text in original)
    by_code = {code: text.split("|") for code, text in original}
    assigned = set()
    for table in ("shortcuts", "fixed_first_shortcuts"):
        dictionary = root / "package" / f"xhup_flow_{table}.dict.yaml"
        for row in dictionary.read_text().splitlines():
            if "\t" not in row:
                continue
            text, code, *_ = row.split("\t")
            if code in assigned or (code in by_code and by_code[code][0] != text):
                raise ValueError("invalid protected assignment")
            assigned.add(code)
    protected = sum(code in assigned for code, _ in original)
    static = {phase: [] for phase in PHASES}
    reach = {"open": [], "extended": []}
    changes = {phase: {} for phase in PHASES}
    for line in lines:
        if line.startswith("STATIC "):
            match = STATIC.fullmatch(line)
            if not match:
                raise ValueError("incomplete or failed static results")
            static[match[1]].append(tuple(map(int, match.groups()[1:])))
        elif line.startswith("REACH "):
            match = REACH.fullmatch(line)
            if not match:
                raise ValueError("incomplete or failed reachability results")
            reach[match[1]].append(int(match[2]))
        elif line.startswith("RANK\t"):
            _, phase, code, text, before, after = line.split("\t")
            before, after = int(before), int(after)
            key = (code, text)
            if (phase not in ("clean", "learned") or key in changes[phase]
                    or not 1 <= before <= len(by_code.get(code, ()))
                    or by_code[code][before - 1] != text or after < 1
                    or before == after or (code in assigned and 1 in (before, after))):
                raise ValueError("invalid individual rank change")
            changes[phase][key] = (before, after)
    for phase, records in static.items():
        if (len(records) != 2 or any(row[0] <= 0 for row in records)
                or tuple(map(sum, zip(*records))) != (
                    coverage["static"]["rows"], mappings, protected, len(changes[phase]))):
            raise ValueError(f"partial {phase} traversal or missing rank evidence")
    for kind, records in reach.items():
        if (len(records) != {"open": 2, "extended": 4}[kind] or min(records) <= 0
                or sum(records) != coverage[kind]["rows"]):
            raise ValueError(f"partial {kind} traversal")
    return {"mappings": mappings, "protected": protected,
            "changed": {phase: len(changes[phase]) for phase in PHASES}}


def expected_receipt(root, plan, index, log):
    if not 0 <= index < plan["count"]:
        raise ValueError("invalid partition index")
    lines = log.read_text().splitlines()
    if any(lines.count(banner) != 1 for banner in BANNERS):
        raise ValueError("missing or duplicate full-audit completion")
    if any(line.startswith("FAIL") or "NOT RUN" in line for line in lines):
        raise ValueError("failed/skipped audit evidence")
    coverage = {kind: plan["inputs"][kind]["parts"][index] for kind in KINDS}
    return {"version": 2, "plan_sha256": digest(root / "plan.json"),
            "measured": verified_results(root, index, lines, coverage),
            "revision": plan["revision"], "run": plan["run"], "index": index,
            "count": plan["count"], "exit_code": 0,
            "log_sha256": digest(log),
            "coverage": coverage}


def execute(root, out, revision, run, index):
    plan = validate(root, revision, run)
    if not 0 <= index < plan["count"]:
        raise ValueError("invalid partition index")
    repo = Path(__file__).resolve().parents[2]
    head = subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=repo,
                                   text=True).strip()
    if head != revision:
        raise ValueError("checkout revision mismatch")
    # A contaminated environment must never silently select focused mode.
    env = {key: value for key, value in os.environ.items()
           if not key.startswith(("XHUP_AUDIT_", "XHUP_REPLAY_"))}
    env["XHUP_AUDIT_SHARDS"] = "2"
    out.mkdir(parents=True, exist_ok=True)
    log = out / f"audit-{index}.log"
    parts = root / "parts" / str(index)
    command = ["bash", str(repo / "tests/librime/run-flow-audit.sh"),
               str(root / "package"), str(parts / "static.manifest"),
               str(root / "xhup-cli"), str(parts / "extended.manifest"),
               str(parts / "open.manifest")]
    with log.open("x") as stream:
        subprocess.run(command, stdout=stream, stderr=subprocess.STDOUT,
                       env=env, cwd=repo, check=True)
    write_json(out / f"receipt-{index}.json",
               expected_receipt(root, plan, index, log))


def collect(root, out, revision, run):
    plan = validate(root, revision, run)
    wanted = {f"receipt-{i}.json" for i in range(plan["count"])}
    if {p.name for p in out.glob("receipt-*.json")} != wanted:
        raise ValueError("missing/extra receipt")
    if {p.name for p in out.glob("audit-*.log")} != {
            f"audit-{i}.log" for i in range(plan["count"])}:
        raise ValueError("missing/extra log")
    results = []
    changes = []
    for i in range(plan["count"]):
        receipt = json.loads((out / f"receipt-{i}.json").read_text())
        if receipt != expected_receipt(root, plan, i, out / f"audit-{i}.log"):
            raise ValueError("receipt does not match complete partition")
        results.append(receipt["measured"])
        changes.extend(line[5:] for line in (out / f"audit-{i}.log").read_text().splitlines()
                       if line.startswith("RANK\t"))
    review = out / "rank-changes.tsv"
    review.write_text("phase\tcode\ttext\tlegacy_rank\tjoint_rank\n" +
                      "".join(line + "\n" for line in sorted(changes)))
    return {"version": 2, "revision": revision, "run": run,
            "joint": {"mappings": sum(p["mappings"] for p in results),
                      "protected": sum(p["protected"] for p in results),
                      "rank_changes_sha256": digest(review),
                      "changed": {phase: sum(p["changed"][phase] for p in results)
                                  for phase in PHASES}},
            "plan_sha256": digest(root / "plan.json"),
            "partitions_completed": plan["count"],
            "rows": {kind: plan["inputs"][kind]["rows"] for kind in KINDS}}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mode", choices=("prepare", "run", "collect"))
    parser.add_argument("--root", type=Path, required=True)
    parser.add_argument("--out", type=Path)
    parser.add_argument("--revision", required=True)
    parser.add_argument("--run", required=True)
    parser.add_argument("--count", type=int, default=16)
    parser.add_argument("--index", type=int)
    args = parser.parse_args()
    root = args.root.resolve()
    if args.mode == "prepare":
        partitions(root, args.count, write=True)
        plan = expected_plan(root, args.count, args.revision, args.run)
        if {kind: plan["inputs"][kind]["rows"] for kind in KINDS} != EXPECTED:
            raise ValueError("full frozen spelling and vocabulary coverage required")
        write_json(root / "plan.json", plan)
        validate(root, args.revision, args.run)
    else:
        if args.out is None:
            parser.error("--out is required")
        if args.mode == "run":
            if args.index is None:
                parser.error("--index is required")
            execute(root, args.out, args.revision, args.run, args.index)
        else:
            report = collect(root, args.out, args.revision, args.run)
            if report["rows"] == EXPECTED and (
                    report["joint"]["mappings"] != 197719
                    or report["joint"]["protected"] != 2959):
                raise ValueError("full frozen spelling and vocabulary coverage required")
            write_json(args.out / "coverage.json", report)
            print(json.dumps(report, indent=2))


if __name__ == "__main__":
    main()
