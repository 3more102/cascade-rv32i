"""Instruction operand counts are checked before field encoding."""
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

ROOT=Path(__file__).resolve().parents[1]

class OperandCountTests(unittest.TestCase):
    def assemble(self, instruction):
        with tempfile.TemporaryDirectory() as folder:
            p=Path(folder)
            src=p/"input.s"
            src.write_text(".text\nstart: "+instruction+"\n", encoding="ascii")
            prefix=p/"result"
            run=subprocess.run([sys.executable,str(ROOT/"tools/asm.py"),str(src),
                                "-o",str(prefix)],capture_output=True,text=True)
            out=prefix.with_suffix(".imem.hex")
            words=out.read_text().splitlines() if out.exists() else []
            return run,words,prefix.with_suffix(".dmem.hex").exists()

    def test_wrong_counts_fail_before_images(self):
        for instr in ("nop x1","ret x1","ecall x1","ebreak x1","fence.i x1",
                      "fence iorw", "add x1,x2,x3,x4","addi x1,x2,7,8",
                      "slli x1,x2,3,4","lw x1,4(x2),x3","sw x1,4(x2),x3",
                      "beq x1,x2,start,x3","lui x1,3,4","auipc x1,3,4",
                      "jal x1,start,x2","jalr x1,x2,3,4","mv x1,x2,x3",
                      "call start,x1","li x1,4,5","csrrw x1,mscratch,x2,x3",
                      "csrw mscratch,x1,x2","add x1,x2,","nop ,",
                      "addi x1,x2,7,","jalr"):
            with self.subTest(instr=instr):
                run,words,data=self.assemble(instr)
                self.assertEqual(run.returncode,1)
                self.assertIn("line 2",run.stderr)
                self.assertIn("operand",run.stderr)
                self.assertEqual(words,[])
                self.assertFalse(data)

    def test_valid_variants(self):
        cases={"nop":"00000013","ret":"00008067","ecall":"00000073",
               "fence":"0000000f","fence iorw,iorw":"0000000f","fence.i":"0000100f",
               "jal start":"000000ef","jal x0,start":"0000006f",
               "jalr x2":"000100e7","jalr x3,4(x2)":"004101e7",
               "jalr x3,x2,4":"004101e7","addi x1,x2,7":"00710093",
               "add x1,x2,x3":"003100b3","lw x1,4(x2)":"00412083"}
        for instr,expected in cases.items():
            with self.subTest(instr=instr):
                run,words,data=self.assemble(instr)
                self.assertEqual(run.returncode,0,run.stderr)
                self.assertEqual(words,[expected])
                self.assertTrue(data)
if __name__=="__main__":
    unittest.main()
