#!/usr/bin/env python3
"""Report exact-menu collisions; frequency cutoffs are diagnostics, not a policy."""
import argparse
from collections import Counter, defaultdict
import csv
import json
from pathlib import Path

DICTIONARIES = ("chars", "shortcuts", "words", "word_shortcuts", "fixed_first_shortcuts")
ROOT = Path(__file__).resolve().parents[2]


def dictionary_rows(path):
    with path.open(encoding="utf-8") as stream:
        for line in stream:
            if line.rstrip() == "...":
                break
        else:
            raise ValueError(f"dictionary header has no terminator: {path}")
        for text, code, weight in csv.reader(stream, delimiter="\t", quoting=csv.QUOTE_NONE):
            yield text, code, int(weight)


def inspect(package, frequencies, core, rare_below=100, usual_at_least=1000):
    codes = defaultdict(dict)
    for layer in DICTIONARIES:
        for text, code, weight in dictionary_rows(package / f"xhup_flow_{layer}.dict.yaml"):
            if text in codes[code]:
                raise ValueError(f"duplicate static relation: {text} at {code}")
            codes[code][text] = weight
    result, affected = {}, []
    for code, choices in sorted(codes.items()):
        ordered = sorted(choices, key=lambda word: (-choices[word], word))
        size = len(ordered)
        top = ordered[:5]
        group = result.setdefault(str(len(code)), Counter())
        group["occupied_codes"] += 1
        group["codes_with_multiple_candidates"] += size > 1
        group["mixed_character_word_codes"] += any(len(word) == 1 for word in ordered) and any(
            len(word) > 1 for word in ordered
        )
        group["first_five_slots"] += len(top)
        group["out_of_core_character_slots"] += sum(len(word) == 1 and word not in core for word in top)
        low = [w for w in top if len(w) == 1 and frequencies.get(w, 0) < rare_below]
        competitive = [w for w in ordered[5:] if len(w) > 1 or frequencies.get(w, 0) >= usual_at_least]
        group["low_score_character_slots"] += len(low)
        if low and competitive:
            group["codes_with_later_word_or_high_score_character"] += 1
            affected.append({"code": code, "top": top, "first_later": competitive[0],
                             "rank": ordered.index(competitive[0]) + 1,
                             "low_score_characters": low})
    totals = sum(result.values(), Counter())
    return {"by_key_length": result, "totals": totals, "affected": affected}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("generated", type=Path)
    parser.add_argument("--low-score-below", type=int, default=100)
    parser.add_argument("--high-score-at-least", type=int, default=1000)
    args = parser.parse_args()
    if not 0 < args.low_score_below < args.high_score_at_least:
        parser.error("expected 0 < low-score-below < high-score-at-least")
    frequency = Counter()
    path = ROOT / "data/frequency/wanxiang_reading_scores.tsv"
    with path.open(encoding="utf-8") as stream:
        for char, _, score in csv.reader((line for line in stream if not line.startswith("#")),
                                         delimiter="\t", quoting=csv.QUOTE_NONE):
            frequency[char] += int(score)
    core = {line.split("\t", 1)[0] for line in (ROOT / "data/hanzi/readings.tsv").read_text().splitlines()}
    result = inspect(args.generated, frequency, core, args.low_score_below, args.high_score_at_least)
    result["score_cutoffs"] = {"low_below": args.low_score_below, "high_at_least": args.high_score_at_least}
    result["scope"] = "unique exact static candidates with explicit source weights, not Flow or observed typing frequency"
    print(json.dumps(result, ensure_ascii=False, indent=2, sort_keys=True))


if __name__ == "__main__":
    main()
