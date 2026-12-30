"""The ISS and native RTL must interpret sparse readmemh word addresses alike."""
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
PY = sys.executable

@unittest.skipUnless(shutil.which("iverilog") and shutil.which("vvp"),
                     "native Icarus simulation required")
class SparseHexTests(unittest.TestCase):
    def test_sparse_imem_dmem_and_native_trace(self):
        with tempfile.TemporaryDirectory() as folder:
            p = Path(folder)
            src = p / "program.s"
            src.write_text("""
.text
_start:
    addi a0, zero, 1
    nop
    nop
    lw t0, 12(zero)
    li t1, 0x12345678
    bne t0, t1, fail
    lw t0, 4(zero)
    bne t0, zero, fail
    lw t0, 20(zero)
    addi t1, zero, 42
    bne t0, t1, fail
    addi a0, zero, 0
fail:
    ecall
""")
            prefix = p / "dense"
            subprocess.run([PY, str(ROOT/"tools/asm.py"), str(src), "-o", str(prefix)],
                           check=True)
            words = prefix.with_suffix(".imem.hex").read_text().splitlines()
            imem, dmem = p/"sparse.imem.hex", p/"sparse.dmem.hex"
            # Two omitted instruction addresses execute default NOPs.
            imem.write_text("@0\n" + words[0] + "\n@3\n" +
                            "\n".join(words[3:]) + "\n")
            # Unwritten data holes are zero. Address 3 is overwritten later.
            dmem.write_text("@3\ndeadbeef\n@5\n0000002a\n@3\n12345678\n")
            sim = p/"sim"
            subprocess.run(["iverilog","-g2005","-DCASCADE_TRACE","-I",str(ROOT/"rtl"),
                            "-o",str(sim),str(ROOT/"tb/tb_cascade.v")] +
                           [str(x) for x in sorted((ROOT/"rtl").glob("*.v"))],check=True)
            rtl, model = p/"rtl.log", p/"model.log"
            hw = subprocess.run(["vvp",str(sim),"+IMEM="+str(imem),"+DMEM="+str(dmem),
                                 "+TRACE="+str(rtl),"+TIMEOUT=200"],
                                capture_output=True,text=True,check=True)
            self.assertIn("RESULT     : PASS", hw.stdout)
            sw = subprocess.run([PY,str(ROOT/"tools/iss.py"),str(imem),
                                 "--dmem-hex",str(dmem),"--limit","200",
                                 "--trace",str(model),"--quiet"],
                                capture_output=True,text=True)
            match = subprocess.run([PY,str(ROOT/"tools/cmptrace.py"),str(rtl),str(model)],
                                   capture_output=True,text=True)
            self.assertEqual(sw.returncode, 0, sw.stdout+sw.stderr+match.stdout)
            self.assertEqual(match.returncode, 0, match.stdout+match.stderr)

if __name__ == "__main__":
    unittest.main()
