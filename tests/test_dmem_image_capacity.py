import subprocess
import sys
import tempfile
import unittest
from pathlib import Path


class DmemCapacityTests(unittest.TestCase):
    def asm(self, folder, size, capacity, prefix="out"):
        source = folder / "input.s"
        source.write_text(".text\necall\n.data\n.space %d\n" % size)
        return subprocess.run([sys.executable, "tools/asm.py", str(source),
                               "-o", str(folder / prefix), "--imem-words", "4",
                               "--dmem-words", str(capacity)], capture_output=True, text=True)

    def test_assembler_rejects_rounded_overflow_before_any_output(self):
        for size, cap in ((5, 1), (9, 2), (33, 8)):
            with self.subTest(size=size, cap=cap), tempfile.TemporaryDirectory() as d:
                folder = Path(d)
                result = self.asm(folder, size, cap)
                self.assertNotEqual(result.returncode, 0)
                self.assertIn("data memory holds", result.stderr)
                self.assertFalse((folder/"out.imem.hex").exists())
                self.assertFalse((folder/"out.dmem.hex").exists())

    def test_assembler_preserves_existing_outputs_on_rejection(self):
        with tempfile.TemporaryDirectory() as d:
            folder = Path(d)
            for suffix in ("imem", "dmem"):
                (folder/("out.%s.hex" % suffix)).write_text("previous\n")
            result = self.asm(folder, 9, 2)
            self.assertNotEqual(result.returncode, 0)
            for suffix in ("imem", "dmem"):
                self.assertEqual((folder/("out.%s.hex" % suffix)).read_text(), "previous\n")

    def test_valid_and_unbounded_assembler_images(self):
        for size, cap, expected in ((0, 1, 1), (3, 1, 1), (4, 1, 1), (9, 0, 3)):
            with self.subTest(size=size, cap=cap), tempfile.TemporaryDirectory() as d:
                folder = Path(d)
                result = self.asm(folder, size, cap)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(len((folder/"out.dmem.hex").read_text().splitlines()), expected)

    def test_iss_rejects_oversized_data_image_before_trace(self):
        with tempfile.TemporaryDirectory() as d:
            folder = Path(d)
            i, m, trace = folder/"i.hex", folder/"d.hex", folder/"trace"
            i.write_text("00000073\n")
            m.write_text("00000000\n" * 3)
            result = subprocess.run([sys.executable, "tools/iss.py", str(i),
                                     "--dmem-hex", str(m), "--dmem-words", "2",
                                     "--trace", str(trace)], capture_output=True, text=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("data memory holds", result.stderr)
            self.assertFalse(trace.exists())

    def test_iss_valid_data_image(self):
        with tempfile.TemporaryDirectory() as d:
            folder = Path(d)
            i, m, trace = folder/"i.hex", folder/"d.hex", folder/"trace"
            i.write_text("00000073\n")
            m.write_text("00000000\n" * 2)
            result = subprocess.run([sys.executable, "tools/iss.py", str(i),
                                     "--dmem-hex", str(m), "--dmem-words", "2",
                                     "--trace", str(trace)], capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(len(trace.read_text().splitlines()), 1)


if __name__ == "__main__":
    unittest.main()
