"""Reject li operands that do not fit any RV32 register representation."""
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]

class LoadImmediateRangeTests(unittest.TestCase):
    def assemble(self, source):
        with tempfile.TemporaryDirectory() as work:
            path = Path(work)
            program = path / "input.s"
            prefix = path / "capture"
            program.write_text(source, encoding="ascii")
            run = subprocess.run([sys.executable, str(ROOT / "tools/asm.py"),
                                  str(program), "-o", str(prefix)],
                                 capture_output=True, text=True, timeout=15)
            files = [prefix.with_suffix(suffix) for suffix in (".imem.hex", ".dmem.hex")]
            words = (files[0].read_text().splitlines() if files[0].exists() else [])
            return run, words, any(f.exists() for f in files)

    def test_out_of_range_does_not_create_image(self):
        for value in (-2147483649, -4294967296, 4294967296, 4294967297,
                      1 << 80, -(1 << 80)):
            with self.subTest(value=value):
                run, words, any_output = self.assemble(f".text\nli x5, {value}\n")
                self.assertEqual(run.returncode, 1)
                self.assertIn("line 2", run.stderr)
                self.assertIn("32-bit", run.stderr)
                self.assertFalse(any_output)

    def test_signed_and_unsigned_boundaries_encode(self):
        for value in (-2147483648, -1, 0, 2047, 2048, 2147483647,
                      2147483648, 4294967295):
            with self.subTest(value=value):
                run, words, _ = self.assemble(f".text\nli x5, {value}\n")
                self.assertEqual(run.returncode, 0, run.stderr)
                self.assertEqual(len(words), 2)
                upper, lower = map(lambda x: int(x,16), words)
                self.assertEqual(upper & 0xFFF, 0x2B7)
                self.assertEqual(lower & 0xFFFFF, 0x28293)
                imm = lower >> 20
                if imm & 0x800:
                    imm -= 0x1000
                self.assertEqual(((upper & 0xFFFFF000) + imm) & 0xFFFFFFFF,
                                 value & 0xFFFFFFFF)

if __name__ == "__main__":
    unittest.main()
