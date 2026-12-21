#!/usr/bin/env python3
"""Build an opt-in Rime overlay from a generated XHUP Flow package and pinned data.

Offline; the output must be a new directory, not a live Rime directory. The
stock Flow and Static files (including default.custom.yaml) are not copied or edited.
"""
import argparse
import hashlib
import json
from pathlib import Path
import re

ROOT = Path(__file__).resolve().parents[1]
REVISION = "db006d283cd1486fd8a3e1403419d651cbb66fe1"
UPSTREAM = "https://github.com/amzxyz/rime-wanxiang-data"
SOURCES = {
    "dicts/jichu.dict.yaml": "721e5b6ee387c0c9bad2e0ef053eb5703f9c6c8d4a561eebe8b0beeeeb3fdf2f",
    "dicts/duoyin.dict.yaml": "b1a4ecf0ce2d9cb047b186f5bc1c1c48e21cd22537d0104bc0a4390736331222",
    "LICENSE": "9e5f1b3c610b9c2da5c313bf81d577a7d1acec686bdb0384edefa6df0f90cd94",
    "LICENSE-SCOPE.md": "41ba4ac41b6a28a117c172dd22fc8cf31ff3902f79737cc22e22b9412af624f4",
}
TONES = str.maketrans(
    {char: dest for chars, dest in zip(
        ("āáǎà", "ēéěè", "īíǐì", "ōóǒò", "ūúǔù", "üǖǘǚǜ", "ńňǹ", "ḿ"),
        "aeiouvnm",
    ) for char in chars}
)
LETTER_KEYS = re.compile("[a-z]+", flags=re.ASCII)


def sha256(path):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def tab_rows(path, *, rime=False):
    with path.open(encoding="utf-8") as stream:
        if rime:
            for line in stream:
                if line.strip() == "...":
                    break
            else:
                raise ValueError(f"dictionary has no header terminator: {path.name}")
        for line in stream:
            if line.strip() and not line.startswith("#"):
                yield line.rstrip("\r\n").split("\t")


def short_code(sounds):
    """Xiaohe's fixed word formula, not a claim of official dictionary membership."""
    if len(sounds) < 4 or len(sounds) % 2 or not LETTER_KEYS.fullmatch(sounds):
        raise ValueError("expected two or more encoded Xiaohe syllables")
    if len(sounds) == 4:
        return sounds
    if len(sounds) == 6:
        return sounds[0] + sounds[2] + sounds[4:]
    return sounds[0] + sounds[2] + sounds[4] + sounds[-2]


def sound_map():
    layout = ROOT / "data/double_pinyin"
    initials, finals, zeroes = (
        dict(tab_rows(layout / f"{part}.tsv"))
        for part in ("initials", "finals", "zero_initials")
    )
    keys = sorted(initials, key=len, reverse=True)
    sounds = {}
    for syllable in (ROOT / "data/pinyin/xhup_input_syllables.txt").read_text().splitlines():
        if syllable in zeroes:
            sounds[syllable] = zeroes[syllable]
        else:
            start = next(i for i in keys if syllable.startswith(i) and syllable[len(i):] in finals)
            sounds[syllable] = initials[start] + finals[syllable[len(start):]]
    return sounds


def reading_inventory():
    inventory = {}
    hanzi = ROOT / "data/hanzi"
    for name in ("readings.tsv", "readings_official_ext.tsv"):
        for char, reading, _ in tab_rows(hanzi / name):
            inventory.setdefault(char, set()).update(reading.translate(TONES).split())
    return inventory


def approved_flow_rows(package):
    """Bind the base words to the generated package's local manifest."""
    manifest = json.loads((package / "xhup_flow.runtime-manifest.json").read_text())
    filename = "xhup_flow_flow.dict.yaml"
    identity, = (r for r in manifest["artifacts"] if r["path"] == filename)
    path = package / filename
    if sha256(path) != identity["sha256"] or path.stat().st_size != identity["bytes"]:
        raise ValueError("base Flow dictionary does not match its generated manifest")
    # Keep sound paths separate from the two-key/four-key collision projections.
    words, primitives = {}, set()
    for text, code, weight in tab_rows(path, rime=True):
        if len(text) == 1 and len(code) == 2:
            primitives.add((text, code))
        elif len(text) >= 2 and len(code) == len(text) * 2:
            words[text, code] = int(weight)
    return words, primitives


def add_new_words(upstream, existing, primitives):
    sounds, readings = sound_map(), reading_inventory()
    additions = {}
    for name in SOURCES:
        if not name.endswith(".dict.yaml"):
            continue
        for fields in tab_rows(upstream / name, rime=True):
            if len(fields) != 3:
                continue
            word, pinyin, weight = fields
            pinyin = pinyin.translate(TONES).split()
            if not 2 <= len(word) <= 16 or len(word) != len(pinyin):
                continue
            if not weight.isascii() or not weight.isdigit():
                continue
            parts = [sounds.get(syllable) for syllable in pinyin]
            if any(
                part is None or syllable not in readings.get(char, ())
                or (char, part) not in primitives
                for char, syllable, part in zip(word, pinyin, parts)
            ):
                continue
            relation = word, "".join(parts)
            if relation not in existing:
                # Most-evidenced observation, not cross-source frequency summation.
                additions[relation] = max(additions.get(relation, 0), int(weight))
    return additions


def generate(package, upstream, output, selected=None):
    for name, expected in SOURCES.items():
        if sha256(upstream / name) != expected:
            raise ValueError(f"upstream bytes do not match the pinned snapshot: {name}")
    words, primitives = approved_flow_rows(package)
    additions = add_new_words(upstream, words, primitives)
    static_name = "xhup_flow_{}.dict.yaml"
    # No duplicate (text, code) in the overlay if already accepted by frozen Static.
    # This is also why most two-character words need no separate four-key alias.
    static = {
        (text, code) for table in ("words", "chars", "shortcuts", "word_shortcuts", "fixed_first_shortcuts")
        for text, code, _ in tab_rows(package / static_name.format(table), rime=True)
    }
    want_short = {
        (text, code) for text, code, _ in tab_rows(package / static_name.format("words"), rime=True)
        if len(text) >= 3
    }
    # Optional editorial targets may only use a real attested full sound path.
    if selected:
        selected_texts = {row[0] for row in tab_rows(selected)}
        for key in words:
            if key[0] in selected_texts:
                want_short.add(key)
        if selected_texts - {text for text, _ in want_short}:
            raise ValueError("a selected term has no exact sound path in the base package")
    # Independently documented formula example, not a copied official table.
    aliases = {("他乡遇故知", "txyv"): 64}
    for text, code in want_short:
        relation = text, short_code(code)
        aliases[relation] = max(aliases.get(relation, 0), words[text, code])
    aliases = {key: value for key, value in aliases.items() if key not in static}
    rows = dict(aliases)
    for key, value in additions.items():
        if key not in static:
            rows[key] = max(rows.get(key, 0), value)
    # Existing static tables retain their byte identity; a separate translator
    # provides the priority fence, not weights that compete across layers.
    output.mkdir()
    with (output / "xhup_four_extra.dict.yaml").open("w", encoding="utf-8", newline="\n") as f:
        f.write('---\nname: xhup_four_extra\nversion: "preview-1"\nsort: by_weight\nuse_preset_vocabulary: false\n...\n')
        for (text, code), weight in sorted(rows.items(), key=lambda row: (
            len(row[0][1]), row[0][1], -row[1], row[0][0]
        )):
            f.write(f"{text}\t{code}\t{weight}\n")
    for name in ("xhup_four_key.schema.yaml", "xhup_four_extra.schema.yaml"):
        (output / name).write_bytes((ROOT / "tests/librime/history/four-key" / name).read_bytes())
    (output / "LICENSE.wanxiang.txt").write_bytes((upstream / "LICENSE").read_bytes())
    existing_texts = {text for text, _ in words}
    report = {
        "base": {"unique_word_code_pairs": len(words), "unique_word_texts": len(existing_texts)},
        "added_exact_sound_paths": len(additions),
        "added_distinct_word_texts": len({text for text, _ in additions if text not in existing_texts}),
        "additional_four_key_aliases": len(aliases),
        "total_distinct_word_texts": len(existing_texts | {text for text, _ in additions}),
        "base_flow_sha256": sha256(package / "xhup_flow_flow.dict.yaml"),
        "overlay_rows": len(rows),
        "upstream_revision": REVISION,
        "upstream_sha256": SOURCES,
    }
    (output / "stats.json").write_text(json.dumps(report, indent=2, sort_keys=True) + "\n")
    (output / "试用说明.md").write_text(
        (ROOT / "docs/four-key-preview.md").read_text(encoding="utf-8")
        + f"\n数据来源：万象拼音数据与工具中心 / amzxyz，CC BY 4.0。"
        f"固定版本：{UPSTREAM}/tree/{REVISION}。本预览对上游数据去声调、转码、去重并过滤。"
        "许可证见 LICENSE.wanxiang.txt，逐文件 SHA-256 见 stats.json。\n",
        encoding="utf-8",
    )
    return report


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("package", type=Path)
    parser.add_argument("upstream", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--terms", type=Path, help="optional TSV: the first column lists editorial terms")
    args = parser.parse_args()
    print(json.dumps(generate(args.package, args.upstream, args.output, args.terms), indent=2))


if __name__ == "__main__":
    main()
