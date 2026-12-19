"""Exercise the co-simulation checker through its command-line interface."""
import pathlib
import subprocess
import sys
import tempfile
import unittest


CHECKER = pathlib.Path(__file__).resolve().parents[1] / "tools" / "cmptrace.py"
ORDINARY = "00000004 00500193 03 00000005 0 00000000 00000000 0"
COUNTER = "00000008 b00021f3 03 00000012 0 00000000 00000000 0"


class TraceComparisonTest(unittest.TestCase):
    def compare(self, rtl, ref):
        with tempfile.TemporaryDirectory() as path:
            root = pathlib.Path(path)
            (root / "rtl.log").write_text(rtl + "\n", encoding="ascii")
            (root / "ref.log").write_text(ref + "\n", encoding="ascii")
            return subprocess.run(
                [sys.executable, str(CHECKER), str(root / "rtl.log"),
                 str(root / "ref.log")], capture_output=True, text=True,
                check=False,
            )

    def test_unknown_rtl_result_cannot_match_a_known_value(self):
        result = self.compare(ORDINARY.replace("00000005", "xxxxxxxx"), ORDINARY)
        self.assertEqual(result.returncode, 1, result.stdout)
        self.assertIn("rd_wdata", result.stdout)

    def test_unknown_rtl_counter_is_not_a_model_wildcard(self):
        for unknown in ("xxxxxxxx", "000000xx", "zzzzzzzz"):
            with self.subTest(unknown=unknown):
                result = self.compare(COUNTER.replace("00000012", unknown),
                                      COUNTER.replace("00000012", "xxxxxxxx"))
                self.assertEqual(result.returncode, 1, result.stdout)
                self.assertIn("rd_wdata", result.stdout)

    def test_reference_counter_wildcard_matches_known_rtl(self):
        result = self.compare(COUNTER, COUNTER.replace("00000012", "xxxxxxxx"))
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertIn("MATCH: 1", result.stdout)

    def test_reference_pc_is_never_a_wildcard(self):
        result = self.compare(ORDINARY, ORDINARY.replace("00000004", "xxxxxxxx"))
        self.assertEqual(result.returncode, 1, result.stdout)
        self.assertIn("pc", result.stdout)

    def test_equal_but_malformed_fixed_width_words_do_not_match(self):
        for row in (ORDINARY.replace("00500193", "500193"),
                    ORDINARY.replace("00000005", "not-ahex")):
            with self.subTest(row=row):
                result = self.compare(row, row)
                self.assertEqual(result.returncode, 1, result.stdout)
                self.assertIn("MALFORMED", result.stdout)

    def test_defined_case_insensitive_trace_and_numeric_mismatch(self):
        valid = COUNTER.replace("b00021f3", "B00021F3")
        self.assertEqual(self.compare(valid, COUNTER).returncode, 0)
        mismatch = self.compare(COUNTER.replace("00000012", "00000013"), COUNTER)
        self.assertEqual(mismatch.returncode, 1, mismatch.stdout)
        self.assertIn("MISMATCH", mismatch.stdout)


if __name__ == "__main__":
    unittest.main()
