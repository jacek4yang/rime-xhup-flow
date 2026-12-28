#!/usr/bin/env python3
"""Build or independently verify the Mint input method package on Ubuntu 24.04."""

import argparse
import io
import json
import os
import shlex
import subprocess
import tarfile
import tempfile
from hashlib import sha256
from pathlib import Path

from check_product_version import check as product_version
from rime_archive import payloads

ROOT = Path(__file__).resolve().parents[2]
PKG = "xhup-flow-ime"
LIB = "usr/lib/xhup-flow/"
IME = "usr/share/xhup-flow/ime/"
BIN = "usr/bin/xhup-flow-setup"
APP = "usr/share/applications/xhup-flow-setup.desktop"
LICENSE = f"usr/share/doc/{PKG}/copyright"
DEPENDENCIES = (
    "fcitx5 (>= 5.1), fcitx5-rime, fcitx5-frontend-gtk3, "
    "fcitx5-frontend-gtk4, im-config, librime-bin (>= 1.10), "
    "librime-plugin-lua, librime-data, rime-prelude, python3 (>= 3.11), "
    "python3-gi, gir1.2-gtk-3.0, python3-yaml"
)


def filename(version):
    return f"xhup-flow-input-method-v{version}-linux-mint-22.3-amd64.deb"


def metadata(version, size):
    debian = version.replace("-rc.", "~rc.") + "-1"
    return f"""Package: {PKG}
Version: {debian}
Architecture: amd64
Section: utils
Priority: optional
Maintainer: XHUP Flow contributors <jacek4yang@users.noreply.github.com>
Homepage: https://github.com/jacek4yang/rime-xhup-flow
Installed-Size: {size}
Depends: {DEPENDENCIES}
Recommends: fcitx5-config-qt, fcitx5-frontend-qt5, fcitx5-frontend-qt6
Description: XHUP Flow Chinese input method for Fcitx5 and Rime
 Open XHUP Flow Input Method from the application menu after installation.
 Set up or restore Chinese input for this login without changing other users.
 Includes the joint decoder and offline dictionaries. Trainer is optional.
""".encode()


def compile_probe(source, output):
    flags = subprocess.check_output(
        ["pkg-config", "--cflags", "--libs", "rime"], text=True
    )
    subprocess.run(
        [
            "cc",
            "-std=c11",
            "-Wall",
            "-Wextra",
            "-Werror",
            "-O2",
            "-fPIE",
            "-pie",
            "-Wl,-z,relro,-z,now",
            "-fno-ident",
            "-s",
            source,
            *shlex.split(flags),
            "-o",
            output,
        ],
        check=True,
    )
    binary = output.read_bytes()
    if binary[:5] != b"\x7fELF\x02" or binary[18:20] != b"\x3e\0":
        raise ValueError("Expected amd64 ELF probe")
    return binary


def expected(contents, root=ROOT):
    version = product_version(root)
    revision = subprocess.check_output(
        ["git", "-C", root, "rev-parse", "HEAD"], text=True
    ).strip()
    installer = root / "installer/linux"
    runtime = root / "tests/librime"
    data = {IME + name: (blob, 0o644) for name, blob in contents.items()}
    data[BIN] = ((installer / "xhup-flow-setup").read_bytes(), 0o755)
    data[APP] = ((installer / "xhup-flow-setup.desktop").read_bytes(), 0o644)
    data[LICENSE] = (
        contents["NOTICE.md"] + b"\n\n" + (root / "LICENSE").read_bytes(),
        0o644,
    )
    helpers = {
        name: ((installer / name).read_bytes(), 0o644)
        for name in (
            "config.py",
            "frontend.py",
            "install.py",
            "journal.py",
            "legacy.json",
        )
    }
    fixture = "shape-boundary-space.tsv"
    helpers[fixture] = ((runtime / fixture).read_bytes(), 0o644)
    with tempfile.TemporaryDirectory() as temporary:
        for name, source in (
            ("probe", runtime / "runtime_default.c"),
            ("deploy-menu", installer / "deploy.c"),
        ):
            helpers[name] = (compile_probe(source, Path(temporary) / name), 0o755)
    receipt = {
        "revision": revision,
        "version": version,
        "files": {k: sha256(v).hexdigest() for k, v in contents.items()},
        "tools": {k: sha256(v[0]).hexdigest() for k, v in helpers.items()},
    }
    helpers["release.json"] = (
        (json.dumps(receipt, indent=2, sort_keys=True) + "\n").encode(),
        0o644,
    )
    data.update({LIB + k: v for k, v in helpers.items()})
    size = sum((len(v[0]) + 1023) // 1024 for v in data.values())
    return data, {"control": (metadata(version, size), 0o644)}


def check_tar(raw, expected_files):
    seen = set()
    directories = {p.as_posix() for name in expected_files for p in Path(name).parents}
    with tarfile.open(fileobj=io.BytesIO(raw), mode="r:") as archive:
        for member in archive:
            name = member.name.removeprefix("./")
            if (
                member.uid
                or member.gid
                or name in seen
                or member.name not in (".", "./" + name)
            ):
                raise ValueError("Unexpected package ownership, path or duplicate")
            seen.add(name)
            if member.isdir() and name in directories and member.mode == 0o755:
                continue
            if not member.isreg() or name not in expected_files:
                raise ValueError(f"Unexpected deb member {name}")
            blob, mode = expected_files[name]
            if (
                member.mode != mode
                or member.size != len(blob)
                or archive.extractfile(member).read() != blob
            ):
                raise ValueError(f"Deb content or permissions differ at {name}")
    if seen != set(expected_files) | directories:
        raise ValueError("Incomplete deb inventory")


def check(path, data, control):
    if path.is_symlink() or not path.is_file():
        raise ValueError("Expected a regular input method installer")
    for flag, expected_tree in (("--ctrl-tarfile", control), ("--fsys-tarfile", data)):
        check_tar(subprocess.check_output(["dpkg-deb", flag, path]), expected_tree)


def create(path, data, control, root=ROOT):
    if path.exists() or path.is_symlink():
        raise ValueError("Refusing to replace an existing package")
    epoch = subprocess.check_output(
        ["git", "-C", root, "show", "-s", "--format=%ct", "HEAD"], text=True
    ).strip()
    with tempfile.TemporaryDirectory() as tmp:
        stage = Path(tmp) / "tree"
        for directory, tree in ((stage, data), (stage / "DEBIAN", control)):
            for name, (blob, mode) in tree.items():
                item = directory / name
                item.parent.mkdir(parents=True, exist_ok=True)
                item.write_bytes(blob)
                item.chmod(mode)
                os.utime(item, (int(epoch), int(epoch)))
        for directory in [stage, *stage.rglob("*")]:
            if directory.is_dir():
                directory.chmod(0o755)
                os.utime(directory, (int(epoch), int(epoch)))
        output = Path(tmp) / "input-method.deb"
        subprocess.run(
            [
                "dpkg-deb",
                "--build",
                "--root-owner-group",
                "--threads-max=2",
                "-Zxz",
                "-z6",
                stage,
                output,
            ],
            check=True,
            env={**os.environ, "SOURCE_DATE_EPOCH": epoch},
        )
        check(output, data, control)
        with path.open("xb") as file:
            file.write(output.read_bytes())


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mode", choices=("create", "check"))
    parser.add_argument("package", type=Path)
    parser.add_argument("deb", type=Path)
    args = parser.parse_args()
    version = product_version(ROOT)
    if args.deb.name != filename(version):
        parser.error("installer must be called " + filename(version))
    data, control = expected(payloads(args.package, ROOT, profile="installer"))
    if args.mode == "create":
        create(args.deb, data, control)
    check(args.deb, data, control)
    print(
        f"PASS {args.deb.name} {len(data)} verified files SHA-256 {sha256(args.deb.read_bytes()).hexdigest()}"
    )


if __name__ == "__main__":
    main()
