"""Check that corrupted source provenance and failed observations aren't hidden."""
import tempfile
import unittest
from pathlib import Path

from prepare_chinese_scale import load_codes, prepare
from summarize_chinese_scale import FIELDS, paired, read_results


def token(id_, form, pinyin):
    return f"{id_}\t{form}\t{form}\tNOUN\t_\t_\t0\troot\t_\tTranslit={pinyin}\n"


class ChineseScaleTest(unittest.TestCase):
    def test_scope_reading_boundary_and_duplicates(self):
        codes = dict(ni="ni", wo="wo", ta="ta", zai="zd", shuo="uo")
        readings = {"你": {"ni"}, "我": {"wo"}, "他": {"ta"}, "在": {"zai"}, "说": {"shuo"}}
        valid = token(1, "你我他在说", "nǐwǒtāzàishuō")
        raw = ("# sent_id = first\n" + valid + token(2, "你", "ta")
               + token(3, "abc", "abc") + "# sent_id = repeat\n" + valid).encode()
        rows, stats = prepare(raw, "fixture", codes, readings)
        self.assertEqual(rows, [("fixture-first-01", "niwotazduo", "你我他在说")])
        self.assertEqual(stats["excluded_duplicate"], 1)
        self.assertEqual(stats["excluded_reading_attestation"], 1)
        self.assertEqual(stats["boundary_non_hanzi"], 1)

    def test_canonical_layout_examples(self):
        codes = load_codes()
        self.assertEqual(len(codes), 406)
        self.assertEqual([codes[s] for s in ("zhi", "shuo", "er", "lv")],
                         ["vi", "uo", "er", "lv"])

    def test_report_counts_both_gains_and_losses(self):
        a = {"a": (12, 1, 1, 1, 1, 1, 1), "b": (14, 2, 0, 1, 1, 1, 1)}
        b = {"a": (12, 0, 0, 1, 1, 0, 1), "b": (14, 1, 1, 0, 1, 1, 1)}
        report = paired(a, b, 2)
        self.assertEqual(report["gained_exact_space"], 1)
        self.assertEqual(report["lost_exact_space"], 1)
        self.assertEqual(report["after"]["edit_failures"], 1)
        with self.assertRaises(ValueError):
            paired(a, b, 3)

    def test_result_rejects_invalid_and_repeated_rows(self):
        header = "\t".join(FIELDS) + "\n"
        with tempfile.TemporaryDirectory() as name:
            file = Path(name) / "case.tsv"
            row = "c1\t12\t1\t1\t1\t1\t1\t1\n"
            file.write_text(header + row)
            self.assertTrue(read_results(file)["c1"][2])
            for body in (row + row, row.replace("\t12\t", "\t13\t"), row.replace("\t1\n", "\t0\n")):
                file.write_text(header + body)
                with self.assertRaises(ValueError):
                    read_results(file)


if __name__ == "__main__":
    unittest.main()
