"""Exercise both success and rejection paths for the joint replay."""

import json
import tempfile
import unittest
from pathlib import Path

from paired_joint import Case, compare, fixtures, has_spelling, hits, outcomes


class JointReplay(unittest.TestCase):
    def setUp(self):
        work = tempfile.TemporaryDirectory()
        self.addCleanup(work.cleanup)
        self.root = Path(work.name)
        self.sample = Case("ex", "dnirx", "的你", "pud/shortest")

    def decode(self, row, extra):
        tsv, deep = self.root / "main", self.root / "deep"
        tsv.write_text(
            "id\tkeys\tfirst_page_rank\tspace_exact\tretype_ok\tinput_ok\tdrained\tmenu\n"
            + row
        )
        deep.write_text("id\trank256\tselected_exact\tspace_result\n" + extra)
        return outcomes(tsv, deep, [self.sample])

    def test_require_complete_and_aligned_proof(self):
        first = "ex\t5\t1\t1\t1\t1\t1\t1\n"
        exact = "ex\t1\t1\t2\n"
        self.assertTrue(all(hits(self.decode(first, exact)["ex"]).values()))
        for row, extra in (
            ("", ""),
            (first, ""),
            (first, exact * 2),
            (first, "other\t1\t1\t2\n"),
            (first, "ex\t1\t0\t2\n"),
            (first, "ex\t1\t1\t1\n"),
            ("ex\t5\t0\t0\t1\t1\t1\t1\n", "ex\t0\t0\t0\n"),
            ("ex\t5\t0\t0\t1\t1\t0\t1\n", "ex\t0\t0\t1\n"),
            ("ex\t5\t0\t0\t1\t0\t1\t1\n", "ex\t6\t1\t1\n"),
            ("ex\t5\t0\t0\t0\t1\t1\t1\n", "ex\t6\t1\t1\n"),
            ("ex\t5\t0\t0\t1\t1\t1\t1\n", "ex\t5\t1\t1\n"),
        ):
            with self.subTest(row=row, deep=extra), self.assertRaises(ValueError):
                self.decode(row, extra)

    def test_deep_selection_and_space_are_separate(self):
        rows = self.decode("ex\t5\t0\t0\t1\t1\t1\t1\n", "ex\t256\t1\t1\n")
        self.assertEqual(
            hits(rows["ex"]),
            {"top1": False, "top3": False, "page": False, "deep": True, "space": False},
        )

    def test_lexical_evidence_requires_both_offsets_to_finish(self):
        rows = {"的你": {"other"}, "的": {"de", "d"}, "你": {"ni", "nirx"}}
        self.assertTrue(has_spelling(self.sample, rows))
        rows["你"].remove("nirx")
        self.assertFalse(has_spelling(self.sample, rows))
        rows["的你"].add("dnirx")
        self.assertTrue(has_spelling(self.sample, rows))
        self.assertFalse(has_spelling(Case("e", "dni", "的你好", "x"), rows))

    def test_no_aggregate_offset_for_one_failing_mode(self):
        cases = {
            str(i): Case(
                str(i), "abcd", "测试", "pud/shortest" if i < 100 else "pud/full"
            )
            for i in range(200)
        }
        first = {"rank": 1, "space": 2, "drained": 1}
        second = {"rank": 2, "space": 1, "drained": 1}
        before = {k: first if int(k) < 100 else second for k in cases}
        after = dict.fromkeys(cases, first)
        after["0"] = second
        compare(cases, before, after, self.root)
        after["1"] = second
        with self.assertRaisesRegex(ValueError, "unacceptable quality"):
            compare(cases, before, after, self.root)
        report = json.loads((self.root / "summary.json").read_text())
        self.assertEqual(
            report["failed_margins"],
            [["pud/shortest", m, 2, 100] for m in ("space", "top1")],
        )
        del after["0"]
        with self.assertRaisesRegex(ValueError, "incomplete"):
            compare(cases, before, after, self.root)

    def test_reject_modified_fixture_before_running_binary(self):
        path = self.root / "all.tsv"
        path.write_text(self.sample.line())
        with self.assertRaisesRegex(ValueError, "fixture mismatch"):
            fixtures(path, self.root)
