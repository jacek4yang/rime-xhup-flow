"""Test lossless Rime migrations, ownership and interrupted user transactions."""

import io
import sys
import tarfile
import tempfile
import unittest
from pathlib import Path
from unittest.mock import Mock, patch

import linux_ime
import yaml

SETUP = Path(__file__).resolve().parents[2] / "installer/linux"
sys.path.insert(0, str(SETUP))
import config
import install
import journal

sys.path.pop(0)


def schema(names):
    return yaml.safe_dump({"switches": [{"name": name} for name in names]})


class Configuration(unittest.TestCase):
    def test_implicit_menu_survives(self):
        text = "# mine\npatch:\n  menu/page_size: 6\n  switcher/hotkeys: [Control+F9]\n"
        merged = config.merge_list(text)
        self.assertTrue(merged.startswith(text))
        self.assertIn("schema_list/+", merged)
        self.assertEqual(config.merge_list(merged, remove=True), text)

    def test_literally_preserve_unrelated_options_and_comments(self):
        for key in ("schema_list/+", "schema_list"):
            for entries in (
                (
                    "\n    - schema: luna_pinyin\n    - schema: xhup_flow_static\n"
                    "    - schema: xhup_flow\n    - schema: xhup_fullcode\n    - schema: my_schema"
                ),
                "[{schema: luna_pinyin}, {schema: xhup_four_key}, {schema: my_schema}]",
                "[{schema: luna_pinyin}, {schema: my_schema}]",
            ):
                with self.subTest(key=key, entries=entries):
                    other = "  # user\n  switcher/hotkeys: [Control+F9]\n"
                    text = f"patch:\n  {key}: {entries}\n" + other
                    merged = config.merge_list(text)
                    self.assertTrue(merged.endswith(other))
                    self.assertEqual(merged, config.merge_list(merged))
                    values = yaml.safe_load(merged)["patch"][key]
                    self.assertEqual(values.count({"schema": "xhup_flow"}), 1)
                    for item in values:
                        self.assertNotIn(item["schema"], config.OLD_IDS)
                    removed = config.merge_list(merged, remove=True)
                    self.assertEqual(
                        yaml.safe_load(removed)["patch"][key],
                        [{"schema": "luna_pinyin"}, {"schema": "my_schema"}],
                    )
                    self.assertTrue(removed.endswith(other))

    def test_unambiguous_reset_migration(self):
        settings = {f"switches/@{i}/reset": i % 2 for i in range(len(config.V2))}
        settings["flow/enable_user_dict"] = False
        for flow in (True, False):
            old = yaml.safe_dump({"patch": settings}, default_flow_style=flow)
            new = config.migrate(old, schema(config.V2))
            self.assertEqual(config.migrate(new, schema(config.SWITCHES)), new)
            values = yaml.safe_load(new)["patch"]
            self.assertEqual(len(values), len(config.SWITCHES) + 1)
            for i, name in enumerate(config.SWITCHES):
                self.assertEqual(
                    values[f"switches/@{i}/reset"], config.V2.index(name) % 2
                )
            self.assertFalse(values["flow/enable_user_dict"])
        for v in ("0", "1"):
            text = f"patch:\n  switches/@4/reset: {v}\n"
            self.assertEqual(
                yaml.safe_load(config.migrate(text, schema(config.V2))), {"patch": {}}
            )
            self.assertEqual(config.migrate(text, schema(config.SWITCHES)), text)

    def test_ambiguous_configuration_stops(self):
        for text in (
            "patch: {switches/@4/reset: 0}",
            "patch: {engine/translators: []}",
            "patch: {switches/@4: {name: trial}}",
            "patch: {switches: []}",
            "patch: {switches/@16/reset: 0}",
            "patch: {switches/@4/reset: yes}",
        ):
            with self.subTest(text=text), self.assertRaises(config.Conflict):
                config.migrate(text, schema(["mine", *config.V2]))
        for text in (
            "patch: {schema_list/@0: foo}",
            "patch: {schema_list: {}}",
            "patch: &options {}\npatch: *options\n",
            "patch: {}\npatch: {}",
        ):
            with self.subTest(text=text), self.assertRaises(config.Conflict):
                config.merge_list(text)

    def test_saved_off_and_stale_id(self):
        settings = (
            "var:\n  option:\n    joint_decoder: false\n    ascii_punct: true\n"
            "  previously_selected_schema: xhup_flow_static\n  last_build_time: 1000\n"
        )
        active = config.select(settings)
        self.assertEqual(
            yaml.safe_load(active)["var"],
            {
                "option": {"ascii_punct": True},
                "previously_selected_schema": "xhup_flow",
                "last_build_time": 1000,
            },
        )
        active = active.replace("1000", "2000")
        back = journal.undo_user(settings.encode(), active.encode())
        self.assertEqual(yaml.safe_load(back)["var"]["last_build_time"], 2000)
        self.assertEqual(
            yaml.safe_load(back)["var"]["previously_selected_schema"],
            "xhup_flow_static",
        )
        self.assertNotIn(
            "joint_decoder", config.select("var: {option: {joint_decoder: false}}")
        )


class Transaction(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        base = Path(temporary.name)
        self.paths = journal.Paths(base, base / "config", base / "state", base / "data")
        self.paths.data.mkdir()
        self.frontend = Mock()
        self.path = self.paths.path("xhup_flow.schema.yaml")
        self.path.write_bytes(b"before")
        self.files = {
            "xhup_flow.schema.yaml": b"after",
            "lua/xhup_flow/module.lua": b"new",
        }
        self.metadata = {"action": "install", "installed": True, "added_schema": True}

    def test_crash_before_during_or_after_activation(self):
        for change_count in (0, 1, 2):
            with self.subTest(interrupted=change_count), self.paths.lock():
                tx = self.paths.begin(self.files, self.metadata)
                for key in list(tx["files"])[:change_count]:
                    journal.atomic(self.paths.path(key), self.files[key])
                self.assertTrue(self.paths.recover(self.frontend))
                self.assertEqual(self.path.read_bytes(), b"before")
                self.assertFalse(self.paths.path("lua/xhup_flow/module.lua").exists())
                self.assertFalse(self.paths.recover(self.frontend))
        with self.paths.lock():
            tx = self.paths.begin(self.files, self.metadata)
            self.paths.apply(tx, self.files)
            journal.atomic(self.paths.state / "current", journal.encode(tx["id"]))
            self.paths.recover(self.frontend)
            self.assertEqual(self.path.read_bytes(), b"after")

    def test_prevent_later_overwrite_or_symlink(self):
        with self.paths.lock():
            with self.assertRaises(config.Conflict), self.paths.lock():
                self.fail("parallel installer")
            tx = self.paths.begin(self.files, self.metadata)
            self.paths.apply(tx, self.files)
            self.paths.finish(tx)
            self.path.write_bytes(b"later edit")
            with self.assertRaises(config.Conflict):
                self.paths.inverse(tx)
            self.assertEqual(self.path.read_bytes(), b"later edit")
            self.path.unlink()
            self.path.symlink_to(self.paths.state / "current")
            with self.assertRaises(config.Conflict):
                self.paths.contents("xhup_flow.schema.yaml")
            with self.assertRaises(config.Conflict):
                self.paths.path("../unrelated")

    def test_frontend_failure_is_atomic(self):
        with self.paths.lock():
            self.frontend.apply.side_effect = RuntimeError("cannot activate")
            plan = install.Plan(self.files, self.metadata, {})
            with (
                patch.object(install, "verify_installed"),
                self.assertRaises(RuntimeError),
            ):
                install.transaction(self.paths, self.frontend, plan, self.paths.home)
            self.assertEqual(self.path.read_bytes(), b"before")
            self.assertFalse(self.paths.path("lua/xhup_flow/module.lua").exists())
            self.assertFalse(self.paths.path("user.yaml").exists())
            self.assertFalse(self.paths.load("pending"))
            self.frontend.restore.assert_called_once()

    def test_preserve_edits_after_setup(self):
        with self.paths.lock():
            name = journal.DEFAULT
            added = config.merge_list("patch:\n  menu/page_size: 6\n")
            tx = self.paths.begin({name: added.encode()}, self.metadata)
            self.paths.apply(tx, {name: added.encode()})
            self.paths.finish(tx)
            self.paths.path(name).write_text(added.replace("size: 6", "size: 8"))
            undo = self.paths.inverse(tx)
            self.assertEqual(undo[name], b"patch:\n  menu/page_size: 8\n")

    def test_only_recognized_files_are_managed(self):
        database = self.paths.data / "xhup_flow_user.userdb/never-read"
        database.parent.mkdir()
        database.write_bytes(b"local only")
        with patch.object(install, "LIB", SETUP):
            with self.assertRaises(config.Conflict):
                install.owned(
                    self.paths, {}, {"xhup_flow.schema.yaml": "not-recognized"}
                )
            self.assertEqual(
                install.owned(
                    self.paths,
                    {"owned": {"xhup_flow.schema.yaml": journal.digest(b"before")}},
                    {},
                ),
                {"xhup_flow.schema.yaml": None},
            )
            self.assertEqual(database.read_bytes(), b"local only")


class Package(unittest.TestCase):
    def test_unexpected_script_or_modified_probe_rejected(self):
        for name, value in (("postinst", b"script"), ("control", b"changed")):
            raw = io.BytesIO()
            with tarfile.open(mode="w", fileobj=raw) as data:
                info = tarfile.TarInfo("./" + name)
                info.size = len(value)
                data.addfile(info, io.BytesIO(value))
            with self.assertRaises(ValueError):
                linux_ime.check_tar(raw.getvalue(), {"control": (b"good", 0o644)})


if __name__ == "__main__":
    unittest.main()
