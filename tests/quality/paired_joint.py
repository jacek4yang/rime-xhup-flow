#!/usr/bin/env python3
"""Replay and compare the two public, hash-bound Chinese workloads.

Use unpacked distributions. Measurement never reads an existing Rime profile.
Only the historical executable can select the 2.1 opt-in path. The isolated
graph rerun explains misses, but cannot change or replace measured outcomes.
"""

import argparse
import csv
import hashlib
import json
import re
import shlex
import shutil
import subprocess
import tempfile
from collections import Counter, defaultdict
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass
from functools import cache
from pathlib import Path

HERE = Path(__file__).resolve().parent
LIB = HERE.parent / "librime"
MANIFEST = "xhup_flow.runtime-manifest.json"
BUDGET = json.loads((HERE / "joint-budgets.json").read_text())
LAYERS = (
    "shortcuts",
    "chars",
    "words",
    "word_shortcuts",
    "fixed_first_shortcuts",
    "flow",
)
METRICS = ("space", "top1", "top3", "page", "deep")


def require(condition, reason):
    if not condition:
        raise ValueError(reason)


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


@dataclass(frozen=True)
class Case:
    identifier: str
    raw: str
    text: str
    kind: str

    @property
    def length(self):
        n = len(self.text)
        return "2-3" if n <= 3 else "4-7" if n <= 7 else "8-15" if n <= 15 else "16+"

    def line(self):
        return f"{self.identifier}\t{self.raw}\t{self.text}\n"


def fixtures(pud, scale):
    expected = {
        "pud": json.loads((HERE / "pud-legal-source.json").read_text())[
            "fixture_sha256"
        ]
    }
    for meta in json.loads((HERE / "chinese-scale-sources.json").read_text())[
        "sources"
    ]:
        expected[meta["id"]] = meta["fixture_sha256"]
    cases = {}
    for name, digest in expected.items():
        path = pud if name == "pud" else scale / (name + ".tsv")
        require(sha(path) == digest, f"fixture mismatch at {name}")
        for row in path.read_text().splitlines():
            key, raw, text = row.split("\t")
            mode = key.rsplit("-", 1)[1] if name == "pud" else "phonetic"
            require(key not in cases and re.fullmatch("[a-z]{2,128}", raw), key)
            cases[key] = Case(key, raw, text, f"{name}/{mode}")
    return cases, expected


def package_info(package):
    path = package / MANIFEST
    data = json.loads(path.read_bytes())
    digest = sha(path)
    history = digest == BUDGET["reference"]["runtime_manifest_sha256"]
    require(
        history or data["compiler"]["generator_version"].startswith("3."),
        "expected the published v2.1.0 runtime or a 3.x runtime",
    )
    files = {entry["path"]: entry["sha256"] for entry in data["artifacts"]}
    paths = list(package.rglob("*"))
    require(
        not any(
            p.is_symlink()
            or p.name in ("user.yaml", "sync", "build", "xhup_flow.custom.yaml")
            or ".userdb" in p.name
            for p in paths
        ),
        "expected a clean distribution",
    )
    require(
        {str(p.relative_to(package)) for p in paths if p.is_file()}
        == set(files) | {MANIFEST},
        "unlisted or missing package files",
    )
    for name, checksum in files.items():
        require(sha(package / name) == checksum, f"changed package file {name}")
    facts = {}
    for layer in LAYERS + ("alias_projection",):
        content = (package / f"xhup_flow_{layer}.dict.yaml").read_bytes()
        facts[layer] = hashlib.sha256(content.split(b"\n...\n", 1)[1]).hexdigest()
    return {
        "runtime_manifest": digest,
        "version": data["compiler"]["generator_version"],
        "historical": history,
        "lexical_bodies": facts,
    }


def compile_probe(history, diagnostic, directory):
    which = (
        ("history/v210_misses" if diagnostic else "history/v210_scale")
        if history
        else ("diagnose_misses" if diagnostic else "runtime_chinese_scale")
    )
    output = directory / ("graph" if diagnostic else "replay")
    flags = shlex.split(
        subprocess.check_output(["pkg-config", "--cflags", "--libs", "rime"], text=True)
    )
    common = ["-O2", "-Wall", "-Wextra", "-Werror"]
    obj = output.with_suffix(".o")
    subprocess.run(
        ["cc", "-std=c11", *common, "-c", LIB / (which + ".c"), *flags, "-o", obj],
        check=True,
    )
    subprocess.run(
        [
            "c++",
            "-std=c++17",
            *common,
            LIB / "candidate_match.cc",
            obj,
            *flags,
            "-ldl",
            "-o",
            output,
        ],
        check=True,
    )
    return output


def clean_env(directory):
    return {
        "HOME": str(directory),
        "TMPDIR": str(directory),
        "PATH": "/usr/bin:/bin",
        "LANG": "C.UTF-8",
    }


def read_rows(path, header):
    with path.open() as stream:
        reader = csv.reader(stream, delimiter="\t")
        require(next(reader) == header.split(), f"bad header {path}")
        return list(reader)


def outcomes(tsv, deep, cases):
    rows = read_rows(
        tsv, "id keys first_page_rank space_exact retype_ok input_ok drained menu"
    )
    all_rows = read_rows(deep, "id rank256 selected_exact space_result")
    result = {}
    for case, row, extended in zip(cases, rows, all_rows, strict=True):
        key = case.identifier
        require(
            row[0] == extended[0] == key and key not in result, f"misaligned case {key}"
        )
        keys, page, exact, retype, original, drained, menu = map(int, row[1:])
        rank, selected, space = map(int, extended[1:])
        require(
            keys == len(case.raw) and retype == original == menu == 1,
            f"input failure {key}",
        )
        require(
            0 <= rank <= 256 and page == (rank if rank <= 5 else 0),
            f"inconsistent rank {key}",
        )
        require(
            selected == int(rank > 0) and (rank != 1 or exact),
            f"selection failure {key}",
        )
        require(
            space in (1, 2)
            and drained == 1
            and exact == (space == 2)
            and exact == (rank == 1),
            f"inconsistent commit {key}",
        )
        result[key] = {"rank": rank, "space": space, "drained": drained}
    return result


def lexical_rows(package, misses):
    # Independent of the decoder's edge shortlist, path beam and menu limits.
    # Retain only substrings of the missed targets. Never add them to Rime.
    words = {
        c.text[i:j]
        for c in misses
        for i in range(len(c.text))
        for j in range(i + 1, len(c.text) + 1)
    }
    rows = defaultdict(set)
    for layer in LAYERS:
        with (package / f"xhup_flow_{layer}.dict.yaml").open() as stream:
            for line in stream:
                if line.strip() == "...":
                    break
            for line in stream:
                text, sep, rest = line.partition("\t")
                if sep and text in words:
                    rows[text].add(rest.partition("\t")[0])
    return rows


def has_spelling(case, rows):
    @cache
    def possible(offset, pos):
        if offset == len(case.text):
            return pos == len(case.raw)
        for end in range(offset + 1, len(case.text) + 1):
            for code in rows.get(case.text[offset:end], ()):
                if case.raw.startswith(code, pos) and possible(end, pos + len(code)):
                    return True
        return False

    return possible(0, 0)


def explain_misses(package, profile, shared, graph, cases, rows, work):
    misses = [case for case in cases if not rows[case.identifier]["rank"]]
    if not misses:
        return
    require(all(case.identifier in rows for case in misses), "missing outcome")
    diagnostic = work / "inspection"
    shutil.copytree(profile, diagnostic)
    module = diagnostic / "lua/xhup_flow/native_tail.lua"
    module.rename(module.with_name("native_tail_distribution.lua"))
    shutil.copyfile(LIB / "diagnose_misses.lua", module)
    trace = subprocess.run(
        [graph, diagnostic, shared],
        check=True,
        input="".join(case.line() for case in misses),
        stdout=subprocess.PIPE,
        text=True,
        cwd=work,
        env=clean_env(work),
    ).stdout
    lexicon = lexical_rows(package, misses)
    for case, line in zip(misses, trace.splitlines(), strict=True):
        key, where, state, rank = line.split("\t")
        require(
            key == case.identifier and state in ("bounded", "ready"),
            "trace misalignment",
        )
        require(where in ("pruning", "menu_policy", "edge_gap"), "unknown trace")
        require(int(rank) == 0, f"diagnostic replay differs at {key}")
        if where == "edge_gap":
            where = (
                "lost_segmentation"
                if has_spelling(case, lexicon)
                else "absent_lexical_evidence"
            )
        rows[key].update(miss=where, search=state)


def measure(package, shared, entries, output, workers):
    package = package.resolve()
    info = package_info(package)
    with tempfile.TemporaryDirectory(dir=output) as tmp:
        work = Path(tmp)
        binary = compile_probe(info["historical"], False, work)
        graph = compile_probe(info["historical"], True, work)
        profile = work / "empty"
        shutil.copytree(package, profile)
        # Measurement profiles have no history. This is the only test patch.
        # The clean installation and learning acceptance use a separate runner.
        (profile / "xhup_flow.custom.yaml").write_text(
            "patch:\n  flow/enable_user_dict: false\n"
        )
        with (output / "deploy.log").open("wb") as log:
            subprocess.run(
                ["rime_deployer", "--build", profile, shared, profile / "build"],
                env=clean_env(work),
                cwd=work,
                check=True,
                stdout=log,
                stderr=log,
            )
        (profile / "user.yaml").unlink(missing_ok=True)
        require(not list(profile.rglob("*.userdb*")), "unexpected learning state")

        def shard(index):
            # Disjoint subsets, preserved input order within each process.
            cases = entries[
                len(entries) * index // workers : len(entries) * (index + 1) // workers
            ]
            home = work / str(index)
            home.mkdir()
            path = home / "inputs.tsv"
            path.write_text("".join(case.line() for case in cases))
            user = home / "profile"
            shutil.copytree(profile, user)
            tsv, deep, log = (
                output / f"{index:02d}.{ext}" for ext in ("tsv", "deep", "log")
            )
            with tsv.open("xb") as main, log.open("xb") as err:
                subprocess.run(
                    [binary, user, shared, path, deep],
                    check=True,
                    cwd=home,
                    env=clean_env(home),
                    stdout=main,
                    stderr=err,
                )
            lines = log.read_text().splitlines()
            plugin = [
                line.split(" ", 1)[-1]
                for line in lines
                if line.startswith("XHUP_LUA_LIBRARY ")
            ]
            require(
                len(plugin) == 1
                and lines[-1].endswith(f" cases={len(cases)} input_or_edit_failures=0"),
                f"incomplete native evidence for shard {index}",
            )
            return (sha(Path(plugin[0])), lines[-1].split()[1]), outcomes(
                tsv, deep, cases
            )

        with ThreadPoolExecutor(max_workers=workers) as pool:
            results = list(pool.map(shard, range(workers)))
        identities = {identity for identity, _ in results}
        require(len(identities) == 1, "inconsistent librime or Lua implementations")
        info["plugin_sha256"], info["librime"] = identities.pop()
        rows = {key: status for _, group in results for key, status in group.items()}
        require(
            list(rows) == [case.identifier for case in entries], "incomplete shard set"
        )
        explain_misses(package, profile, shared, graph, entries, rows, work)
        require(not list(work.rglob("*.userdb*")), "learning state was created")
    return {"runtime": info, "rows": rows}


def hits(row):
    rank = row["rank"]
    return {
        "space": row["space"] == 2 and row["drained"] == 1,
        "top1": rank == 1,
        "top3": 0 < rank <= 3,
        "page": 0 < rank <= 5,
        "deep": 0 < rank <= 256,
    }


def classify(row):
    if row["rank"] == 1:
        return "exact" if hits(row)["space"] else "commit_failure"
    if row["rank"]:
        return "poor_ranking"
    return row["miss"]


def compare(cases, before, after, output):
    limits = BUDGET["targets"]["max_net_loss_fraction"]
    require(set(limits) == set(METRICS), "incomplete margins")
    require(cases.keys() == before.keys() == after.keys(), "incomplete or mixed replay")
    require(cases, "empty replay")
    counts, changes, breaches = defaultdict(Counter), [], []
    for key, case in cases.items():
        old, new = before[key], after[key]
        left, right = hits(old), hits(new)
        for bucket in ("all", case.length):
            data = counts[(case.kind, bucket)]
            data["cases"] += 1
            for metric in METRICS:
                data[metric + "_before"] += int(left[metric])
                data[metric + "_after"] += int(right[metric])
                data[metric + "_won"] += int(right[metric] and not left[metric])
                data[metric + "_lost"] += int(left[metric] and not right[metric])
        if old != new:
            changes.append(
                [
                    key,
                    case.kind,
                    case.length,
                    old["rank"],
                    new["rank"],
                    int(left["space"]),
                    int(right["space"]),
                    classify(old),
                    classify(new),
                ]
            )
    columns = ["cases"] + [
        f"{metric}_{field}"
        for metric in METRICS
        for field in ("before", "after", "won", "lost")
    ]
    with (output / "scores.tsv").open("w") as stream:
        writer = csv.writer(stream, delimiter="\t", lineterminator="\n")
        writer.writerow(["kind", "characters", *columns])
        for (kind, length), stats in sorted(counts.items()):
            writer.writerow([kind, length, *(stats[field] for field in columns)])
            if length == "all":
                for metric in METRICS:
                    loss = stats[metric + "_lost"] - stats[metric + "_won"]
                    if loss > limits[metric] * stats["cases"]:
                        breaches.append([kind, metric, loss, stats["cases"]])
    with (output / "changes.tsv").open("w") as stream:
        writer = csv.writer(stream, delimiter="\t", lineterminator="\n")
        writer.writerow(
            [
                "id",
                "kind",
                "characters",
                "rank_before",
                "rank_after",
                "space_before",
                "space_after",
                "cause_before",
                "cause_after",
            ]
        )
        writer.writerows(changes)
    reasons = {}
    for label, rows in (("before", before), ("after", after)):
        reasons[label] = {}
        for kind in sorted({case.kind for case in cases.values()}):
            sample = [rows[key] for key, case in cases.items() if case.kind == kind]
            reasons[label][kind] = {
                "top1": Counter(map(classify, sample)),
                "space_wrong": sum(s["space"] == 1 for s in sample),
                "space_no_commit": sum(s["space"] == 0 for s in sample),
                "space_not_drained": sum(not s["drained"] for s in sample),
            }
    (output / "summary.json").write_text(
        json.dumps(
            {
                "cases": len(cases),
                "causes": reasons,
                "net_loss_limits": limits,
                "failed_margins": breaches,
            },
            indent=2,
            sort_keys=True,
        )
        + "\n"
    )
    require(not breaches, f"unacceptable quality changes {breaches}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("before", type=Path, help="unpacked published 2.1.0 ZIP")
    parser.add_argument("after", type=Path, help="unpacked candidate ZIP")
    parser.add_argument("pud", type=Path, help="prepared all.tsv")
    parser.add_argument(
        "scale", type=Path, help="directory of prepared GSDSimp and HK TSVs"
    )
    parser.add_argument("output", type=Path, help="new output directory")
    parser.add_argument("--shared", type=Path, default=Path("/usr/share/rime-data"))
    parser.add_argument("--workers", type=int, default=4)
    args = parser.parse_args()
    require(1 <= args.workers <= 32, "workers must be 1..32")
    cases, expected = fixtures(args.pud, args.scale)
    baseline, candidate = package_info(args.before), package_info(args.after)
    require(
        baseline["historical"] and not candidate["historical"],
        "expected historical then production",
    )
    require(
        baseline["lexical_bodies"] == candidate["lexical_bodies"],
        "lexical data changed",
    )
    out = args.output.resolve()
    out.mkdir(mode=0o700)
    receipts = []
    for part, package in (("before", args.before), ("after", args.after)):
        (out / part).mkdir()
        evidence = measure(
            package,
            args.shared.resolve(),
            list(cases.values()),
            out / part,
            args.workers,
        )
        evidence.update(
            fixtures=expected,
            workers=args.workers,
            budgets_sha256=sha(HERE / "joint-budgets.json"),
        )
        (out / f"{part}.json").write_text(
            json.dumps(evidence, sort_keys=True, indent=2) + "\n"
        )
        receipts.append(evidence)
    old, new = receipts
    for key in ("plugin_sha256", "librime"):
        require(old["runtime"][key] == new["runtime"][key], f"mismatched {key}")
    compare(cases, old["rows"], new["rows"], out)


if __name__ == "__main__":
    main()
