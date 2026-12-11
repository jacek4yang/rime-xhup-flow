#!/usr/bin/env python3
"""Make a frozen pure-Chinese typing fixture; never consult candidate output."""
import argparse
from collections import Counter
import hashlib
import json
from pathlib import Path
import re
import subprocess

from prepare_ud_corpus import is_hanzi, parse_syllables

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]


def digest(raw):
    return hashlib.sha256(raw).hexdigest()


def load_codes():
    layout = ROOT / "data/double_pinyin"
    def load(name):
        return dict(line.split("\t") for line in (layout / f"{name}.tsv").read_text().splitlines())
    initials, finals, zeroes = map(load, ("initials", "finals", "zero_initials"))
    codes = {}
    for syllable in (ROOT / "data/pinyin/xhup_input_syllables.txt").read_text().splitlines():
        if syllable in zeroes:
            codes[syllable] = zeroes[syllable]
        else:
            initial = max((key for key in initials if syllable.startswith(key)
                           and syllable[len(key):] in finals), key=len)
            codes[syllable] = initials[initial] + finals[syllable[len(initial):]]
    if len(codes) != 406 or any(not re.fullmatch("[a-z]{2}", code) for code in codes.values()):
        raise ValueError("unexpected canonical Xiaohe inventory")
    return codes


def read_hanzi_readings():
    readings = {}
    for line in (ROOT / "data/hanzi/readings.tsv").read_text().splitlines():
        char, syllable, _ = line.split("\t")
        readings.setdefault(char, set()).add(syllable)
    return readings


def simplified_text(words, executable, directory, check):
    for filename, expected in check["sha256"].items():
        if digest((directory / filename).read_bytes()) != expected:
            raise ValueError(f"OpenCC data SHA-256 mismatch: {filename}")
    version = subprocess.check_output(
        [executable, "--version"], text=True, stderr=subprocess.STDOUT
    ).splitlines()
    if f"Version: {check['version']}" not in version:
        raise ValueError("unexpected OpenCC version")
    response = subprocess.run([executable, "-c", str(directory / "t2s.json")],
                              input="\n".join(words) + "\n", text=True,
                              encoding="utf-8", check=True, capture_output=True)
    normalized = response.stdout.splitlines()
    if len(normalized) != len(words):
        raise ValueError("OpenCC changed token count")
    return dict(zip(words, normalized))


def token_rows(raw):
    sentence = ""
    for line in raw.decode("utf-8").splitlines():
        if line.startswith("# sent_id = "):
            sentence = line.removeprefix("# sent_id = ")
            if not sentence or not re.fullmatch("[a-zA-Z0-9_.:-]+", sentence):
                raise ValueError("invalid sentence identity")
            yield (sentence, None)
        elif line and not line.startswith("#"):
            fields = line.split("\t")
            if len(fields) != 10 or not sentence:
                raise ValueError("invalid CoNLL-U row")
            if fields[0].isdigit():
                yield (sentence, fields)


def prepare(raw, source, codes, readings, conversion=None):
    stats, cases, chunks, seen = Counter(), [], [], set()
    current, serial, sentence_ids = "", 0, set()

    def flush():
        nonlocal serial
        if not chunks:
            return
        serial += 1
        word = "".join(token[0] for token in chunks)
        key = "".join(token[1] for token in chunks)
        chunks.clear()
        stats["contiguous_runs"] += 1
        if not 5 <= len(word) <= 64:
            stats["excluded_run_length"] += 1
            return
        if (word, key) in seen:
            stats["excluded_duplicate"] += 1
            return
        seen.add((word, key))
        cases.append((f"{source}-{current}-{serial:02d}", key, word))

    for sid, fields in token_rows(raw):
        if fields is None:
            flush()
            if sid in sentence_ids:
                raise ValueError(f"duplicate sentence identity: {sid}")
            sentence_ids.add(sid)
            current, serial = sid, 0
            stats["sentences"] += 1
            continue
        stats["tokens"] += 1
        term = fields[1]
        if not is_hanzi(term):
            flush()
            stats["boundary_non_hanzi"] += 1
            continue
        simplified = term if conversion is None else conversion[term]
        if len(simplified) != len(term) or not is_hanzi(simplified):
            flush()
            stats["excluded_normalization"] += 1
            continue
        context = dict(field.split("=", 1) for field in fields[9].split("|") if "=" in field)
        possibilities = parse_syllables(context.get("Translit", "").lstrip("'"), len(simplified), codes)
        # Check every annotated syllable against its character. Never invent a
        # pronunciation by guessing a dictionary's first reading for a polyphone.
        if not possibilities or len(possibilities) != 1:
            flush()
            stats["excluded_transliteration"] += 1
            continue
        phones, = possibilities
        if any(s not in readings.get(c, ()) for c, s in zip(simplified, phones)):
            flush()
            stats["excluded_reading_attestation"] += 1
            continue
        chunks.append((simplified, "".join(codes[p] for p in phones)))
    flush()
    stats["eligible_cases"] = len(cases)
    return cases, dict(sorted(stats.items()))


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("input_dir", type=Path)
    ap.add_argument("output", type=Path)
    ap.add_argument("--manifest", type=Path, default=HERE / "chinese-scale-sources.json")
    ap.add_argument("--opencc", default="opencc")
    ap.add_argument("--opencc-data", type=Path, required=True)
    args = ap.parse_args()
    manifest = json.loads(args.manifest.read_text())
    if manifest.get("schema") != 1:
        raise ValueError("unsupported corpus manifest")
    codes, readings = load_codes(), read_hanzi_readings()
    partitions = {}
    for src in manifest["sources"]:
        name = src["id"]
        if not re.fullmatch("[a-z0-9]+", name) or name in partitions:
            raise ValueError("missing, invalid, or duplicate source identity")
        raw = (args.input_dir / src["filename"]).read_bytes()
        if digest(raw) != src["sha256"]:
            raise ValueError(f"source SHA-256 mismatch: {src['id']}")
        conversion = None
        if src["normalization"] == "opencc-t2s":
            choices = sorted({fields[1] for _, fields in token_rows(raw)
                              if fields is not None and is_hanzi(fields[1])})
            conversion = simplified_text(choices, args.opencc, args.opencc_data, manifest["opencc"])
        elif src["normalization"] != "already simplified":
            raise ValueError(f"unsupported normalization: {name}")
        rows, stats = prepare(raw, src["id"], codes, readings, conversion)
        data = "".join("\t".join(row) + "\n" for row in rows).encode("utf-8")
        if not rows or ("fixture_sha256" in src and digest(data) != src["fixture_sha256"]):
            raise ValueError(f"empty or changed fixture: {src['id']}")
        partitions[src["id"]] = (data, {"counts": stats, "fixture_sha256": digest(data),
                                       "characters": sum(len(row[2]) for row in rows)})
    args.output.mkdir()
    for name, (data, _) in partitions.items():
        (args.output / f"{name}.tsv").write_bytes(data)
    summary = {name: data[1] for name, data in partitions.items()}
    (args.output / "prepare.json").write_text(json.dumps(summary, indent=2, sort_keys=True) + "\n")
    print(json.dumps(summary, indent=2))


if __name__ == "__main__":
    main()
