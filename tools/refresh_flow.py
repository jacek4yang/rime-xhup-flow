"""Fetch pinned Wanxiang inputs or use a directory of pre-downloaded snapshots.
Run from the repository root. Writes a proposed Flow-only TSV to stdout.
"""

import sys
import unicodedata
import urllib.request
from hashlib import sha256
from pathlib import Path

REV = "58e9de925edb21e4c8ca9bbdc906c5e0a6f0fcbc"
HASH = {
    "jichu": "7c34c8a648745db346fe405fadfad3a42a5b94e8274a938c80e3f4ae65e03ca4",
    "duoyin": "ce9592586d3a3beac7853c9f38f6579af00c8d83898e33117ce4bb1e0d1bb3b1",
}


def fetch(name):
    url = f"https://raw.githubusercontent.com/amzxyz/rime-wanxiang-data/{REV}/dicts/{name}.dict.yaml"
    if len(sys.argv) == 2:
        data = (Path(sys.argv[1]) / name).read_bytes()
    else:
        with urllib.request.urlopen(url, timeout=90) as response:
            data = response.read()
    if sha256(data).hexdigest() != HASH[name]:
        raise ValueError("snapshot mismatch: " + name)
    return data.decode().splitlines()


def pairs(path):
    with open(path, encoding="utf8") as stream:
        for line in stream:
            if not line.startswith("#"):
                yield tuple(line.strip().split("\t")[:2])


def normalize(s):
    s = unicodedata.normalize("NFD", s).replace("u\u0308", "v")
    return "".join(c for c in s if not unicodedata.combining(c))


valid = set(pairs("data/hanzi/readings.tsv"))
known = set(Path("data/pinyin/xhup_input_syllables.txt").read_text().splitlines())
terms = {}
for source in HASH:
    for line in fetch(source):
        fields = line.split("\t")
        if len(fields) != 3 or not fields[2].isdigit():
            continue
        word, reading, score = fields
        if not 3 <= len(word) <= 4 or int(score) < 64:
            continue
        syllables = normalize(reading).split()
        if len(syllables) != len(word) or any(
            p not in known or (ch, p) not in valid for ch, p in zip(word, syllables)
        ):
            continue
        terms[word] = max(terms.get(word, (0, "")), (int(score), " ".join(syllables)))
for name in [
    "wanxiang_base_words",
    "wanxiang_extended_words",
    "technical_terms",
    "chinese_phrase_chunks",
]:
    for word, reading in pairs(f"data/words/{name}.tsv"):
        if word in terms and (
            terms[word][1] == reading or not name.startswith("wanxiang")
        ):
            del terms[word]
print("# CC BY 4.0 | amzxyz/rime-wanxiang-data | jichu + duoyin |", REV)
for word, (_, reading) in sorted(terms.items()):
    print(word, reading, sep="\t")
