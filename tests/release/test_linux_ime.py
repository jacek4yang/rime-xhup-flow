"""Test lossless Rime migrations, ownership and interrupted user transactions."""

import importlib.util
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
            self.assertEqual(len(values), len(config.V3) + 1)
            for i, name in enumerate(config.V3):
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

    def test_neural_switch_does_not_reinterpret_existing_positions(self):
        patch = "patch: {switches/@5/reset: 0, switches/@6/reset: 1}"
        self.assertEqual(config.migrate(patch, schema(config.V3)), patch)
        enabled = "patch: {switches/@7/reset: 1}"
        self.assertEqual(config.migrate(enabled, schema(config.SWITCHES)), enabled)
        with self.assertRaises(config.Conflict):
            config.migrate(enabled, schema(config.V3))
        self.assertIn("@6/reset", config.migrate(enabled, schema(config.V2)))
        self.assertNotIn("@7/reset", config.migrate(enabled, schema(config.V2)))

    def test_v1_preserves_quick_hint_and_refuses_later_positions(self):
        old = schema(("ascii_mode", "ascii_punct", "full_shape", "quick_hint"))
        patch = "patch: {switches/@3/reset: 0}"
        self.assertEqual(config.migrate(patch, old), patch)
        with self.assertRaises(config.Conflict):
            config.migrate("patch: {switches/@4/reset: 0}", old)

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

    def test_restart_previous_frontend_on_reopen_during_file_changes(self):
        with self.paths.lock():
            tx = self.paths.begin(self.files, self.metadata)
            journal.atomic(self.paths.state / "restart", b"1")
            self.paths.apply(tx, self.files)
        self.assertTrue(self.paths.interrupted())
        self.frontend.restart = False
        self.assertEqual(install.run(self.paths, self.frontend, "install"), "recovered")
        self.assertTrue(self.frontend.restart)
        self.frontend.restore.assert_called_once()
        self.assertFalse(self.paths.interrupted())
        self.assertEqual(self.path.read_bytes(), b"before")

    def test_restart_if_interrupted_after_exit_before_pending(self):
        with self.paths.lock():
            journal.atomic(self.paths.state / "restart", b"1")
        self.frontend.restart = False
        self.assertEqual(install.run(self.paths, self.frontend, "install"), "recovered")
        self.assertTrue(self.frontend.restart)
        self.frontend.start.assert_called_once()
        self.frontend.stop.assert_not_called()
        self.assertFalse(self.paths.interrupted())

    def test_preserve_unowned_directories_on_recovery(self):
        with self.paths.lock():
            other = self.paths.state / "verify-unrelated"
            other.mkdir()
            with self.paths.workspace() as root:
                (root / "compile.tmp").write_bytes(b"synthetic")
                # Moving the original and replacing its path must not grant
                # ownership over a different directory.
                root.rename(self.paths.state / "moved")
                root.mkdir()
                (root / "user.txt").write_bytes(b"keep")
            self.assertTrue(other.exists())
            self.assertEqual((root / "user.txt").read_bytes(), b"keep")
            with self.paths.workspace() as root:
                (root / "compile.tmp").write_bytes(b"synthetic")
                self.paths.clear_workspace()
                self.assertFalse(root.exists())
            self.assertFalse(self.paths.load("staging"))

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

    def test_reinstall_identifies_migrated_switches_after_removal(self):
        custom = b"patch:\n  switches/@4/reset: 0\n"
        source = schema(config.SWITCHES).encode()
        files = {install.SCHEMA: source, journal.CUSTOM: custom}
        verified = {k: journal.digest(v) for k, v in files.items()}
        with self.paths.lock():
            active = self.paths.begin(
                files, {**self.metadata, "verified_files": verified}
            )
            self.paths.apply(active, files)
            self.paths.finish(active)
            removal = {install.SCHEMA: None}
            removed = self.paths.begin(
                removal, {"action": "remove", "installed": False}
            )
            self.paths.apply(removed, removal)
            self.paths.finish(removed)

            def migrate(patch):
                previous = install.schema_for_migration(
                    self.paths, self.paths.info(), patch
                )
                return config.migrate(patch.decode(), previous).encode()

            self.assertEqual(migrate(custom), custom)
            # An edit while uninstalled might target a different switch layout.
            with self.assertRaises(config.Conflict):
                migrate(custom.replace(b": 0", b": 1"))
            # A new explicit schema takes precedence over the removal record.
            self.path.write_text(schema(config.V2))
            self.assertNotIn(b"switches", migrate(custom))
            self.path.unlink()
            slot = removed["files"][install.SCHEMA]["slot"]
            (self.paths.state / removed["id"] / str(slot)).write_bytes(b"corrupt")
            with self.assertRaisesRegex(config.Conflict, "Backup"):
                migrate(custom)

    def test_login_resumes_exact_files_and_rolls_back_both_steps(self):
        inventory = {install.SCHEMA: journal.digest(b"after")}
        compiled = "build/xhup_flow.schema.yaml"
        files = {
            install.SCHEMA: b"after",
            compiled: b"deployed",
            install.BUILD_DEFAULT: b"menu",
            journal.DEFAULT: b"patch: {}",
            journal.IM: b"run_im fcitx5",
            journal.RESUME: install.AFTER_LOGIN,
        }
        verified = {
            k: journal.digest(files.get(k))
            for k in (
                *inventory,
                compiled,
                install.BUILD_DEFAULT,
                *install.MENU_SOURCES,
                journal.DEFAULT,
                journal.CUSTOM,
            )
        }
        meta = dict(
            self.metadata,
            owned=inventory,
            compiled=[compiled],
            revision="new",
            resume=True,
            verified_files=verified,
        )
        with self.paths.lock():
            tx = self.paths.begin(files, meta)
            self.paths.apply(tx, files)
            self.paths.finish(tx)
            self.paths.path(journal.USER).write_text("var: {last_build_time: 42}")
            root = self.paths.home / "staged"
            with (
                patch.object(install, "check_engine") as check,
                patch.object(install, "probe", return_value="ready"),
            ):
                resume = install.resume_install(
                    self.paths, tx, {"revision": "new"}, inventory, root
                )
                self.assertEqual(resume.metadata["resume_of"], tx["id"])
                self.assertEqual(resume.learning, "ready")
                self.assertEqual((root / compiled).read_bytes(), files[compiled])
                self.assertFalse((root / journal.USER).exists())
                check.assert_called_once_with(root)
                self.paths.path(compiled).write_bytes(b"changed")
                self.assertIsNone(
                    install.resume_install(
                        self.paths, tx, {"revision": "new"}, inventory, root
                    )
                )
                self.paths.path(compiled).write_bytes(files[compiled])
            resume.files[journal.RESUME] = None
            step = self.paths.begin(resume.files, resume.metadata)
            self.paths.apply(step, resume.files)
            self.paths.finish(step)
            undo = install.stage_rollback(self.paths, self.paths.info())
            self.assertEqual(undo.files[install.SCHEMA], b"before")
            self.assertIsNone(undo.files[journal.IM])
            self.assertNotIn(journal.RESUME, undo.files)
            self.assertNotIn(journal.USER, undo.files)

    def test_login_probe_only_copies_the_measured_bytes(self):
        compiled = "build/xhup_flow.schema.yaml"
        verified = {
            name: None
            for name in (
                install.BUILD_DEFAULT,
                journal.DEFAULT,
                journal.CUSTOM,
                *install.MENU_SOURCES,
            )
        }
        verified[compiled] = journal.digest(b"measured")
        meta = dict(
            self.metadata,
            id="prior",
            owned={},
            compiled=[compiled],
            revision="new",
            resume=True,
            verified_files=verified,
        )
        paths = Mock()
        measured = iter((b"measured", b"modified"))
        paths.contents.side_effect = lambda name: (
            next(measured)
            if name == compiled
            else install.AFTER_LOGIN
            if name == journal.RESUME
            else None
        )
        root = self.paths.home / "staged"
        with (
            patch.object(install, "check_engine"),
            patch.object(install, "probe", return_value="ready"),
        ):
            install.resume_install(paths, meta, {"revision": "new"}, {}, root)
        self.assertEqual((root / compiled).read_bytes(), b"measured")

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


class Frontend(unittest.TestCase):
    def setUp(self):
        spec = importlib.util.spec_from_file_location("frontend", SETUP / "frontend.py")
        self.frontend = importlib.util.module_from_spec(spec)
        with patch.dict(sys.modules, {"gi.repository": Mock()}):
            spec.loader.exec_module(self.frontend)
        self.controller = Mock()
        self.controller.bus.call_sync.return_value.unpack.return_value = ("/context",)
        self.check = self.frontend.LiveCheck(self.controller)
        self.check.loop.pending.return_value = False
        self.check.call = Mock(return_value=(True,))

    def test_needs_live_menu_and_cancels_probes(self):
        # An idle controller or a previously displayed panel is insufficient.
        self.check.first = "去"
        with patch.object(self.frontend.time, "monotonic", side_effect=[0, 1]):
            self.assertFalse(self.check.accepts("q", "去"))
        self.assertEqual(
            [c.args[2] for c in self.check.call.call_args_list],
            [ord("q"), ord("q"), 0xFF1B, 0xFF1B],
        )
        signal = Mock()
        signal.unpack.return_value = [None] * 4 + [[("1", "去 text")]]
        self.check.receive(None, None, None, None, "UpdateClientSideUI", signal)
        self.assertEqual(self.check.first, "去")
        self.check.receive(None, None, None, None, "CommitString", signal)
        with self.assertRaises(config.Conflict):
            self.check.key(ord("q"))

    def test_mixed_code_is_required_even_after_warmup(self):
        for mixed in (False, True):
            with self.subTest(mixed=mixed):
                self.check.accepts = Mock(side_effect=(False, True, mixed))
                with patch.object(self.frontend.time, "sleep"):
                    if mixed:
                        self.check.run()
                    else:
                        with self.assertRaises(config.Conflict):
                            self.check.run()
                self.assertEqual(
                    [c.args[0] for c in self.check.accepts.call_args_list],
                    ["q", "q", "dnirx"],
                )
                self.assertEqual(self.check.call.call_args.args[0], "DestroyIC")
                self.check.loop.pop_thread_default.assert_called()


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
