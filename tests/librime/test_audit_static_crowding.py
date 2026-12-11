from pathlib import Path
from tempfile import TemporaryDirectory
import unittest

from audit_static_crowding import DICTIONARIES, inspect


class CrowdingTest(unittest.TestCase):
    def test_low_score_inside_page_and_higher_or_word_outside(self):
        with TemporaryDirectory() as directory:
            root = Path(directory)
            for name in DICTIONARIES:
                (root / f"xhup_flow_{name}.dict.yaml").write_text("...\n", encoding="utf-8")
            (root / "xhup_flow_chars.dict.yaml").write_text(
                "...\n西\txia\t6\n鳛\txia\t4\n𬶮\txia\t3\n卌\txia\t2\n鳃\txia\t1\n",
                encoding="utf-8",
            )
            (root / "xhup_flow_word_shortcuts.dict.yaml").write_text(
                "...\n西岸\txia\t5\n", encoding="utf-8"
            )
            result = inspect(root, {"西": 3470, "鳃": 1610},
                             {"西", "鳛", "卌", "鳃"})
        self.assertEqual(result["totals"]["codes_with_multiple_candidates"], 1)
        self.assertEqual(result["totals"]["low_score_character_slots"], 3)
        self.assertEqual(result["totals"]["out_of_core_character_slots"], 1)
        self.assertEqual([(v["first_later"], v["rank"]) for v in result["affected"]], [("鳃", 6)])


if __name__ == "__main__":
    unittest.main()
