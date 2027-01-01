#!/usr/bin/env python3
"""Reproduce both IME assets and run the shipping probe from their actual contents."""

import argparse
import json
import subprocess
import tempfile
import zipfile
from hashlib import sha256
from pathlib import Path

import linux_ime
import rime_archive
from check_generated_runtime_sources import MANIFEST, compile_reference
from check_product_version import check as product_version

ROOT = Path(__file__).resolve().parents[2]


def file_digest(path):
    return sha256(path.read_bytes()).hexdigest()


def qualify(directory, revision, evidence, package=None):
    head = subprocess.check_output(
        ["git", "-C", ROOT, "rev-parse", "HEAD"], text=True
    ).strip()
    if revision != head or subprocess.check_output(
        ["git", "-C", ROOT, "status", "--porcelain", "--untracked-files=no"]
    ):
        raise ValueError("A clean checkout of the exact build source is required")
    version = product_version(ROOT)
    archive = directory / f"xhup-flow-rime-v{version}.zip"
    deb = directory / linux_ime.filename(version)
    with compile_reference(ROOT) as reference:
        installer = rime_archive.payloads(
            package or reference.directory, ROOT, reference, profile="installer"
        )
        data, control = linux_ime.expected(installer)
    with compile_reference(ROOT, profile="portable") as reference:
        portable = rime_archive.payloads(reference.directory, ROOT, reference)
        schema = "xhup_flow.schema.yaml"
        expected = installer[schema].replace(b"  enable_user_dict: true\n", b"  enable_user_dict: false\n")
        for switch in (b"context_ranker", b"user_memory"):
            key = b"  - name: " + switch + b"\n    reset: "
            expected = expected.replace(key + b"0\n", key + b"1\n")
        if portable != {**installer, schema: expected, MANIFEST: portable[MANIFEST]}:
            raise ValueError("Only learning and session defaults may differ between ZIP and DEB")
        if package is not None:
            directory.mkdir(exist_ok=True, parents=True)
            rime_archive.create(archive, portable)
            linux_ime.create(deb, data, control)
        rime_archive.check(archive, portable)
        linux_ime.check(deb, data, control)
    runtime_hashes = {
        "portable": sha256(portable[MANIFEST]).hexdigest(),
        "installer": sha256(installer[MANIFEST]).hexdigest(),
    }
    report = {
        "version": version,
        "revision": head,
        "runtime_manifests": runtime_hashes,
        "sha256": {path.name: file_digest(path) for path in (archive, deb)},
        "checks": {},
    }
    evidence.mkdir(mode=0o700, exist_ok=False, parents=True)
    # All fixtures are public. Never open a login's existing Rime profile.
    with tempfile.TemporaryDirectory() as private:
        base = Path(private)
        with zipfile.ZipFile(archive) as verified:
            verified.extractall(base / "portable")
        subprocess.run(["dpkg-deb", "-x", deb, base / "deb"], check=True)
        lib = base / "deb" / linux_ime.LIB
        release = json.loads((lib / "release.json").read_bytes())
        if release["revision"] != head or release["version"] != version:
            raise ValueError("Installer metadata does not match the source")
        for name, path in (
            ("portable", base / "portable"),
            ("installer", base / "deb" / linux_ime.IME),
        ):
            if file_digest(path / MANIFEST) != runtime_hashes[name]:
                raise ValueError("Runtime identity mismatch")
            run = base / f"{name}-default"
            command = [ROOT / "tests/librime/run-default.sh", path, run]
            if name == "portable":
                command.append("--session-only")
            subprocess.run(command, check=True)
            log = (run / "probe.log").read_bytes()
            (evidence / f"{name}.log").write_bytes(log)
            if (
                log.count(b"PASS ") != 9
                or b"PASS dnirx queries=5 origin=lattice span=5" not in log
            ):
                raise ValueError("Missing fresh live joint proof")
            report["checks"][name] = sha256(log).hexdigest()
            neural = (run / "neural.log").read_bytes()
            if b"PASS neural switch, head, sessions, backspace and commit" not in neural.splitlines():
                raise ValueError("Missing default-on neural replay proof")
            (evidence / f"{name}-neural.log").write_bytes(neural)
            report["checks"][name + "_neural"] = sha256(neural).hexdigest()
            if name == "portable":
                if b"learning=off" not in log.splitlines():
                    raise ValueError("Portable ZIP must run without personal learning by default")
                for phase in ("first", "restart"):
                    proof = run / f"session-{phase}.log"
                    (evidence / proof.name).write_bytes(proof.read_bytes())
                    report["checks"][proof.stem] = file_digest(proof)
            if name == "installer":
                # Test the exact probe ELF and fixture installed on the target.
                home = base / "home"
                home.mkdir(mode=0o700)
                command = [
                    lib / "probe",
                    run / "profile",
                    "/usr/share/rime-data",
                    lib / "shape-boundary-space.tsv",
                ]
                live = subprocess.run(
                    command,
                    stdout=subprocess.PIPE,
                    stderr=subprocess.STDOUT,
                    env={
                        "PATH": "/usr/bin:/bin",
                        "HOME": str(home),
                        "TMPDIR": str(home),
                        "LANG": "C.UTF-8",
                    },
                    check=True,
                )
                if live.stdout.count(b"PASS ") != 9:
                    raise ValueError("Installed preflight did not complete every case")
                (evidence / "installed-preflight.log").write_bytes(live.stdout)
                report["checks"]["installed_preflight"] = sha256(
                    live.stdout
                ).hexdigest()
                subprocess.run(
                    [ROOT / "tests/librime/run-faults.sh", run, base / "fault-tests"],
                    check=True,
                )
                for negative in (base / "fault-tests").glob("*/negative.log"):
                    (evidence / (negative.parent.name + "-negative.log")).write_bytes(
                        negative.read_bytes()
                    )
    summary = json.dumps(report, sort_keys=True, indent=2)
    (evidence / "ime-verification.json").write_text(summary + "\n", encoding="ascii")
    print(summary)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--directory", type=Path, required=True)
    parser.add_argument("--source", required=True)
    parser.add_argument("--evidence", type=Path, required=True)
    parser.add_argument(
        "--create-from", type=Path, help="Create new assets before verifying them"
    )
    args = parser.parse_args()
    qualify(
        args.directory.resolve(), args.source, args.evidence.resolve(), args.create_from
    )


if __name__ == "__main__":
    main()
