"""Pure unit tests; the runtime script exercises all old menus with librime."""
import importlib.util
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
SPEC = importlib.util.spec_from_file_location("four_key", ROOT / "tools/build_four_key_preview.py")
four_key = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(four_key)


class PreviewTests(unittest.TestCase):
    def test_xiaohe_word_code_examples_and_validation(self):
        cases = {
            "ulpb": "ulpb",
            "uurufa": "urfa",
            "taxlyuguvi": "txyv",
            "ffzujniayjvg": "fzjv",
        }
        for syllables, expected in cases.items():
            self.assertEqual(four_key.short_code(syllables), expected)
        for invalid in ("", "x", "ffzuj", "ffzu9j", "a β"):
            with self.assertRaises(ValueError):
                four_key.short_code(invalid)

    def test_flow_dictionary_tamper_is_rejected(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            name = "xhup_flow_flow.dict.yaml"
            source = root / name
            source.write_text("...\n输\tuu\t10\n输入法\tuurufa\t15\n", encoding="utf-8")
            (root / "xhup_flow.runtime-manifest.json").write_text(json.dumps({
                "artifacts": [{"path": name, "sha256": four_key.sha256(source),
                               "bytes": source.stat().st_size}]
            }))
            self.assertEqual(four_key.approved_flow_rows(root), (
                {("输入法", "uurufa"): 15}, {("输", "uu")}
            ))
            source.write_bytes(source.read_bytes().replace(b"15", b"16"))
            with self.assertRaisesRegex(ValueError, "manifest"):
                four_key.approved_flow_rows(root)

    def test_new_readings_require_real_primitives_and_do_not_replace_old_rows(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            name = "examples.dict.yaml"
            (root / name).write_text(
                "...\n内存\tnèi cún\t10\n内存序\tnèi cún xù\t20\n"
                "内存序\tnèi cún yù\t40\n内存序\tnèi cún xù\t30\n",
                encoding="utf-8",
            )
            with patch.object(four_key, "SOURCES", {name: "fixture"}):
                primitives = {("内", "nw"), ("存", "cy"), ("序", "xu")}
                existing = {("内存", "nwcy"): 99}
                self.assertEqual(four_key.add_new_words(root, existing, primitives),
                                 {("内存序", "nwcyxu"): 30})
                self.assertEqual(four_key.add_new_words(root, existing, primitives - {("序", "xu")}),
                                 {})


if __name__ == "__main__":
    unittest.main()
