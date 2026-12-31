#!/usr/bin/env python3
"""Create/check the public Rime ZIP against an immutable trusted compiler snapshot."""
import argparse
from pathlib import Path
import re
import stat
import zipfile
from check_generated_runtime_sources import compile_reference, verify as verify_runtime


def require_joint(contents, *, profile="portable"):
    """Guard even a perfectly reproducible build of the wrong engine."""
    import yaml
    schema = yaml.safe_load(contents["xhup_flow.schema.yaml"])
    selector = yaml.safe_load(contents["default.custom.yaml"])
    names = [item.get("name") for item in schema.get("switches", [])]
    if (schema["schema"]["schema_id"] != "xhup_flow"
            or selector != {"patch": {"schema_list": [{"schema": "xhup_flow"}]}}
            or "xhup_flow_static.schema.yaml" in contents
            or "xhup_flow.custom.yaml" in contents
            or names != ["ascii_mode", "ascii_punct", "full_shape", "quick_hint",
                         "debug_candidate_annotations", "context_ranker", "user_memory",
                         "neural_ranker"]
            or schema["switches"][-1].get("reset") != 0):
        raise ValueError("The public scheme must have no decoder switch or alternate defaults")
    engine = schema["engine"]
    if (engine.get("translators") != ["punct_translator", "lua_translator@*xhup_flow.native_tail"]
            or "lua_processor@*xhup_flow.guard" not in engine.get("processors", [])
            or engine.get("filters") != ["lua_filter@*xhup_flow.quick_hint",
                                        "lua_filter@*xhup_flow.user_memory", "uniquifier"]
            or any("initial_quality" in value for value in schema.values() if isinstance(value, dict))
            or {"ranking_policy", "enable_mixed_words", "mixed_search", "joint_decoder"} & schema["flow"].keys()):
        raise ValueError("Independent translator, filter or alternate ranking policy")
    learning, session = {"installer": (True, 0), "portable": (False, 1), "off": (False, 0)}[profile]
    if (schema["flow"]["user_dict"] != "xhup_flow_user"
            or schema["flow"]["enable_user_dict"] is not learning
            or any(item.get("reset") != session for item in schema["switches"]
                   if item["name"] in ("context_ranker", "user_memory"))
            or any(schema[key]["enable_user_dict"] is not False
                   for key in ("translator", "flow_aliases", "flow_readonly", "flow_lookup"))):
        raise ValueError("Unexpected native learning or session memory default")
    required = {"guard", "joint_policy", "neural_ranker", "native_tail", "joint_decoder", "mixed_words",
                "prefix_index", "data/mixed_prefixes", "data/joint_scores", "data/native_edges"}
    required.update(f"data/prefix_{i:02d}" for i in range(48))
    if not all(contents.get(f"lua/xhup_flow/{name}.lua") for name in required):
        raise ValueError("Missing joint engine or projection")
    for name, data in contents.items():
        if (name in ("lua/xhup_flow/prefer_exact_word.lua", "lua/xhup_flow/full_span.lua")
                or name.endswith(".lua") and re.search(rb"""(?:get|set)_option\s*\(\s*["']joint_decoder["']""", data)):
            raise ValueError("Retired decoder path in " + name)


def payloads(package, root, reference=None, *, profile="portable"):
    if reference is None:
        with compile_reference(root, profile=profile) as compiled:
            return payloads(package, root, compiled, profile=profile)
    verify_runtime(package, root, reference)
    # Never reopen caller-controlled files after verification. The private
    # compiler output supplies the immutable snapshot, including notices.
    contents = {name: (reference.directory / name).read_bytes() for name in reference.artifacts}
    require_joint(contents, profile=profile)
    return contents


def check(archive, contents):
    require_joint(contents)
    with zipfile.ZipFile(archive) as zipped:
        names = zipped.namelist()
        if len(names) != len(set(names)) or set(names) != set(contents):
            raise ValueError("archive inventory mismatch or duplicate name")
        for name, expected in contents.items():
            if zipped.read(name) != expected:
                raise ValueError(f"archive byte mismatch: {name}")
            member = zipped.getinfo(name)
            mode = member.external_attr >> 16
            if (member.create_system != 3 or not stat.S_ISREG(mode)
                    or stat.S_IMODE(mode) != 0o644 or member.flag_bits & 1):
                raise ValueError(f"unsafe archive member metadata: {name}")
    return len(contents)


def create(archive, contents):
    require_joint(contents)
    # Exclusive output and fixed metadata: no stale archive update or timestamp drift.
    with zipfile.ZipFile(archive, "x", compression=zipfile.ZIP_DEFLATED) as zipped:
        for name, data in sorted(contents.items()):
            info = zipfile.ZipInfo(name, date_time=(1980, 1, 1, 0, 0, 0))
            info.create_system = 3
            info.external_attr = (stat.S_IFREG | 0o644) << 16
            info.compress_type = zipfile.ZIP_DEFLATED
            zipped.writestr(info, data, compresslevel=9)
    return check(archive, contents)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mode", choices=("verify", "create", "check"))
    parser.add_argument("package", type=Path)
    parser.add_argument("archive", type=Path, nargs="?")
    profiles = parser.add_mutually_exclusive_group()
    profiles.add_argument("--session-only", dest="profile", action="store_const", const="portable")
    profiles.add_argument("--no-learning", dest="profile", action="store_const", const="off")
    args = parser.parse_args()
    if args.mode != "verify" and args.archive is None:
        parser.error("create/check require an archive path")
    if args.mode != "verify" and args.profile == "off":
        parser.error("ZIP create/check require a --session-only build")
    profile = args.profile or ("installer" if args.mode == "verify" else "portable")
    contents = payloads(args.package, Path(__file__).resolve().parents[2], profile=profile)
    if args.mode == "verify":
        print(f"PASS Rime package: {len(contents)} exact compiled/generated file identities")
        return
    count = (create if args.mode == "create" else check)(args.archive, contents)
    print(f"PASS Rime archive: {count} exact generated/document/license file identities")


if __name__ == "__main__":
    main()
