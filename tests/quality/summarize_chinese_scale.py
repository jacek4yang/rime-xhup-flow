#!/usr/bin/env python3
"""Checked paired report; do not ship candidate or corpus text."""
import argparse
import csv
from hashlib import sha256
import json
from pathlib import Path

FIELDS = ("id", "keys", "first_page_rank", "space_exact", "retype_ok",
          "input_ok", "drained", "menu")


def read_results(path):
    data = {}
    with path.open(encoding="utf-8") as f:
        reader = csv.DictReader(f, delimiter="\t")
        if tuple(reader.fieldnames or ()) != FIELDS:
            raise ValueError(f"bad result header: {path}")
        for row in reader:
            name = row.pop("id")
            if not name or name in data or None in row or None in row.values():
                raise ValueError(f"duplicate/invalid case: {name}")
            keys, rank, exact, retype, raw, drained, menu = map(int, row.values())
            if not 10 <= keys <= 128 or keys % 2 or not 0 <= rank <= 5:
                raise ValueError(f"bad keys or candidate rank: {name}")
            if any(value not in (0, 1) for value in [exact, retype, raw, drained, menu]):
                raise ValueError(f"non-boolean result: {name}")
            if (rank and not menu) or (exact and not drained):
                raise ValueError(f"impossible candidate result: {name}")
            data[name] = (keys, rank, exact, retype, raw, drained, menu)
    return data


def paired(left, right, expected_count, corpus=None):
    if not left or left.keys() != right.keys() or len(left) != expected_count:
        raise ValueError("case identities missing, replaced, or count differs")
    if any(left[k][0] != right[k][0] for k in left):
        raise ValueError("paired runs did not use the same key counts")

    def metrics(records):
        values = records.values()
        return {"space_exact": sum(row[2] for row in values),
                "correct_on_first_page": sum(row[1] > 0 for row in values),
                "correct_below_first": sum(row[1] > 1 for row in values),
                "input_failures": sum(not row[4] for row in values),
                "edit_failures": sum(not row[3] for row in values),
                "space_left_composition": sum(not row[5] for row in values),
                "no_menu": sum(not row[6] for row in values)}
    def compare(a, b):
        return {"cases": len(a), "before": metrics(a), "after": metrics(b),
                "gained_exact_space": sum(not a[k][2] and b[k][2] for k in a),
                "lost_exact_space": sum(a[k][2] and not b[k][2] for k in a)}

    report = compare(left, right)
    report["by_length"] = {}
    for lo, hi in ((5, 8), (9, 16), (17, 32), (33, 64)):
        members = [k for k, row in left.items() if lo <= row[0] // 2 <= hi]
        if members:
            report["by_length"][f"{lo}-{hi}"] = compare(
                {key: left[key] for key in members}, {key: right[key] for key in members}
            )
    if corpus == "hk":
        # Source boundaries from the pinned upstream README: subtitles 1–650,
        # legislative proceedings 651–1004. Do not call both casual dialogue.
        genres = {"film_subtitles": [], "legislative_proceedings": []}
        for case in left:
            sentence = int(case.split("-")[1])
            if not 1 <= sentence <= 1004:
                raise ValueError(f"HK sentence outside the pinned source range: {case}")
            genres["film_subtitles" if sentence <= 650 else "legislative_proceedings"].append(case)
        report["by_hk_genre"] = {
            name: compare({k: left[k] for k in members}, {k: right[k] for k in members})
            for name, members in genres.items() if members
        }
    return report


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("prepared", type=Path)
    parser.add_argument("results", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    summary = {}
    prepared = json.loads((args.prepared / "prepare.json").read_text())
    for name, fixture in prepared.items():
        raw = (args.prepared / f"{name}.tsv").read_bytes()
        if sha256(raw).hexdigest() != fixture["fixture_sha256"]:
            raise ValueError(f"fixture hash differs: {name}")
        keys_by_case = {}
        for line in raw.decode("utf-8").splitlines():
            case, keys, _ = line.split("\t")
            if case in keys_by_case:
                raise ValueError(f"fixture duplicate: {case}")
            keys_by_case[case] = len(keys)
        before = read_results(args.results / f"before-{name}.tsv")
        after = read_results(args.results / f"after-{name}.tsv")
        for side in (before, after):
            if {case: row[0] for case, row in side.items()} != keys_by_case:
                raise ValueError(f"fixture identity mismatch: {name}")
        summary[name] = {"fixture": fixture, **paired(before, after, fixture["counts"]["eligible_cases"], corpus=name)}
    args.output.write_text(json.dumps(summary, indent=2, sort_keys=True) + "\n")
    print(json.dumps(summary, indent=2, sort_keys=True))


if __name__ == "__main__":
    main()
