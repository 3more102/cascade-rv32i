import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

from tools.asm import AsmError, Assembler


class CsrFieldTests(unittest.TestCase):
    def test_unsigned_address_bounds(self):
        for op in ("csrrw x1,{csr},x2", "csrr x1,{csr}", "csrwi {csr},1"):
            for csr in ("-1", "4096", "0x1340"):
                with self.subTest(op=op, csr=csr):
                    with self.assertRaises(AsmError):
                        Assembler().assemble(op.format(csr=csr))

    def test_unsigned_immediate_bounds(self):
        for op in ("csrrwi x1,mscratch,{imm}", "csrrsi x1,mscratch,{imm}",
                   "csrrci x1,mscratch,{imm}", "csrwi mscratch,{imm}",
                   "csrsi mscratch,{imm}", "csrci mscratch,{imm}"):
            for imm in (-1, 32, 63):
                with self.subTest(op=op, imm=imm):
                    with self.assertRaises(AsmError):
                        Assembler().assemble(op.format(imm=imm))

    def test_valid_edges_and_symbolic_address(self):
        for csr in ("0", "4095", "mscratch"):
            for imm in (0, 31):
                with self.subTest(csr=csr, imm=imm):
                    words, _ = Assembler().assemble("csrrwi x7,%s,%d" % (csr, imm))
                    addr = 0x340 if csr == "mscratch" else int(csr)
                    self.assertEqual(words, [(addr << 20) | (imm << 15) | (5 << 12) | (7 << 7) | 0x73])

    def test_cli_does_not_emit_invalid_instruction(self):
        with tempfile.TemporaryDirectory() as directory:
            source = Path(directory) / "bad.s"
            prefix = Path(directory) / "bad"
            source.write_text("csrrwi x1,mscratch,32\n")
            process = subprocess.run([sys.executable, "tools/asm.py", str(source),
                                      "-o", str(prefix)], capture_output=True, text=True)
            self.assertNotEqual(process.returncode, 0)
            self.assertIn("immediate", process.stderr)
            self.assertFalse(Path(str(prefix)+".imem.hex").exists())
            self.assertFalse(Path(str(prefix)+".dmem.hex").exists())


if __name__ == "__main__":
    unittest.main()
