#!/usr/bin/env python3
"""
mutate.py -- does the regression actually catch anything?

A suite that passes tells you nothing on its own; it has to be shown to
fail when the design is wrong. This injects one deliberate bug at a time
into a scratch copy of the RTL, reruns the regression against it, and
reports which mutant survived.

Each mutation is a defect a real 5-stage core could plausibly ship with:
a missing interlock, an inverted bypass priority, a dropped sign
extension. A surviving mutant is a hole in the test plan, not a
curiosity -- the expected result is that every one of them dies.

    mutate.py                 # all mutants, 4 random programs each
    mutate.py --random 12     # dig harder
"""

import argparse
import os
import re
import shutil
import subprocess
import sys

# Mutants that provably cannot change behaviour. Listing one here is a
# claim that has to be argued, not a way to make the score look better.
EQUIVALENT = {
    "a load in EX/MEM wrongly used as a bypass source":
        "the interlock already keeps every EX consumer away from a load in "
        "EX/MEM, and the one exception (a store's data operand) is corrected "
        "by the MEM-stage bypass, so the guard cannot change any result",
}

RE_FAIL_ROW = re.compile(r"^  (\S+)\s+FAIL\s", re.M)

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)

# (name, file, search, replace)
MUTANTS = [
    ("load-use interlock removed",
     "hazard_unit.v",
     "assign stall_id = load_in_ex && (hit_rs1 || hit_rs2) && !stall_ex;",
     "assign stall_id = 1'b0;"),

    ("branch flush removed",
     "hazard_unit.v",
     "assign flush    = ex_take_branch;",
     "assign flush    = 1'b0;"),

    ("multi-cycle EX interlock removed",
     "hazard_unit.v",
     "assign stall_ex = ex_md_busy;",
     "assign stall_ex = 1'b0;"),

    ("store-data operand no longer exempt from the stall",
     "hazard_unit.v",
     "wire hit_rs2 = id_use_rs2 && id_rs2_at_ex && (id_rs2 == ex_rd);",
     "wire hit_rs2 = id_use_rs2 && (id_rs2 == ex_rd);"),

    ("bypass priority inverted (older result wins)",
     "forward_unit.v",
     "        if      (exmem_ok && (exmem_rd == ex_rs1)) fwd_a = `FWD_EXMEM;\n"
     "        else if (memwb_ok && (memwb_rd == ex_rs1)) fwd_a = `FWD_MEMWB;",
     "        if      (memwb_ok && (memwb_rd == ex_rs1)) fwd_a = `FWD_MEMWB;\n"
     "        else if (exmem_ok && (exmem_rd == ex_rs1)) fwd_a = `FWD_EXMEM;"),

    ("x0 treated as a real bypass source",
     "forward_unit.v",
     "wire memwb_ok = memwb_rf_we &&                   (memwb_rd != 5'd0);",
     "wire memwb_ok = memwb_rf_we;"),

    ("a load in EX/MEM wrongly used as a bypass source",
     "forward_unit.v",
     "wire exmem_ok = exmem_rf_we && !exmem_is_load && (exmem_rd != 5'd0);",
     "wire exmem_ok = exmem_rf_we &&                   (exmem_rd != 5'd0);"),

    ("MEM-stage store-data bypass removed",
     "cascade_core.v",
     "wire [31:0] store_val = store_fwd ? wb_value : mem_rs2_val;",
     "wire [31:0] store_val = mem_rs2_val;"),

    ("lb loses its sign extension",
     "cascade_core.v",
     "`F3_LB : load_data = {{24{ld_byte[7]}},  ld_byte};",
     "`F3_LB : load_data = {24'd0,             ld_byte};"),

    ("sh byte-enables always low half",
     "cascade_core.v",
     "st_strb = boff[1] ? 4'b1100 : 4'b0011;",
     "st_strb = 4'b0011;"),

    ("jalr forgets to clear bit 0",
     "cascade_core.v",
     "wire [31:0] jalr_target = (op_a_fwd + ex_imm) & ~32'd1;",
     "wire [31:0] jalr_target = (op_a_fwd + ex_imm);"),

    ("sra degraded to a logical shift",
     "alu.v",
     "`ALU_SRA : y = a_s >>> sh;",
     "`ALU_SRA : y = a >> sh;"),

    ("shift amount not masked to five bits",
     "alu.v",
     "wire        [4:0]  sh  = b[4:0];",
     "wire        [5:0]  sh  = b[5:0];"),

    ("bge and blt swapped",
     "branch_unit.v",
     "            `F3_BLT : take =  lt;\n"
     "            `F3_BGE : take = !lt;",
     "            `F3_BLT : take = !lt;\n"
     "            `F3_BGE : take =  lt;"),

    ("register file loses its write-first bypass",
     "regfile.v",
     "assign rs1_data = (rs1_addr == 5'd0) ? 32'd0 : (hit1 ? rd_data : regs[rs1_addr]);",
     "assign rs1_data = (rs1_addr == 5'd0) ? 32'd0 : regs[rs1_addr];"),

    ("csrrs with a zero source field writes anyway",
     "cascade_core.v",
     "wire        csr_wr_en   = (ex_csr_op == `CSR_RW) ? 1'b1 : (ex_rs1 != 5'd0);",
     "wire        csr_wr_en   = 1'b1;"),

    # ---- RV32M ----
    ("multiply operands re-read every cycle instead of latched once",
     "mul_div.v",
     "wire signed [65:0] prod = mul_a_r * mul_b_r;",
     "wire signed [65:0] prod = $signed({a_signed & a[31], a}) * "
     "$signed({b_signed & b[31], b});"),

    ("quotient sign never reapplied",
     "mul_div.v",
     "wire [31:0] quotient  = sign_q ? (~q      + 32'd1) : q;",
     "wire [31:0] quotient  = q;"),

    ("remainder takes the divisor's sign instead of the dividend's",
     "mul_div.v",
     "sign_r  <= div_signed && a[31];",
     "sign_r  <= div_signed && b[31];"),

    ("divide-by-zero result not forced to all ones",
     "mul_div.v",
     "wire div_by_zero = (b_r == 32'd0);",
     "wire div_by_zero = 1'b0;"),

    ("MULHSU sign-extends its unsigned operand",
     "mul_div.v",
     "wire b_signed = (funct3[1] == 1'b0);",
     "wire b_signed = 1'b1;"),

    ("multiplier never sign-extends rs1",
     "mul_div.v",
     "wire a_signed = (funct3 != 3'b011);",
     "wire a_signed = 1'b0;"),

    ("divider runs one iteration short",
     "mul_div.v",
     "cnt     <= 6'd32;",
     "cnt     <= 6'd31;"),

    ("MULH returns the low half of the product",
     "mul_div.v",
     "3'b001:  result = prod_r[63:32];                // MULH",
     "3'b001:  result = prod_r[31:0];                 // MULH"),
]


def main():
    ap = argparse.ArgumentParser(description="mutation check for the Cascade regression")
    ap.add_argument("--random", type=int, default=4,
                    help="random programs to include per mutant")
    ap.add_argument("--work", default=os.path.join(ROOT, "build", "mutants"))
    ap.add_argument("--only", help="run just the mutants whose name contains this")
    args = ap.parse_args()

    survivors = []
    rows = []

    for idx, (name, fname, old, new) in enumerate(MUTANTS):
        if args.only and args.only not in name:
            continue
        work = os.path.join(args.work, "m%02d" % idx)
        rtl = os.path.join(work, "rtl")
        shutil.rmtree(work, ignore_errors=True)
        os.makedirs(work, exist_ok=True)
        shutil.copytree(os.path.join(ROOT, "rtl"), rtl)

        path = os.path.join(rtl, fname)
        with open(path) as f:
            text = f.read()
        if text.count(old) != 1:
            rows.append((name, "BROKEN", "pattern matched %d times in %s"
                         % (text.count(old), fname)))
            survivors.append(name)
            continue
        with open(path, "w") as f:
            f.write(text.replace(old, new))

        r = subprocess.run(
            ["python3", os.path.join(HERE, "runtests.py"),
             "--rtl", rtl, "--build", work, "--no-unit",
             "--random", str(args.random), "--timeout", "40000"],
            capture_output=True, text=True)

        killers = RE_FAIL_ROW.findall(r.stdout)
        if r.returncode != 0:
            rows.append((name, "killed", "caught by %d test(s): %s"
                         % (len(killers), ", ".join(killers[:3]) +
                            ("..." if len(killers) > 3 else ""))))
        elif name in EQUIVALENT:
            rows.append((name, "equiv", EQUIVALENT[name]))
        else:
            rows.append((name, "SURVIVED", "no test noticed"))
            survivors.append(name)

        shutil.rmtree(work, ignore_errors=True)

    width = max(len(r[0]) for r in rows) if rows else 10
    print("")
    print("  %-*s  %-8s  %s" % (width, "mutation", "verdict", "detail"))
    print("  " + "-" * (width + 60))
    for name, verdict, detail in rows:
        print("  %-*s  %-8s  %s" % (width, name, verdict, detail))
    print("  " + "-" * (width + 60))
    n_equiv = sum(1 for r in rows if r[1] == "equiv")
    print("  %d/%d mutants killed (%d equivalent, %d surviving)"
          % (len(rows) - len(survivors) - n_equiv, len(rows), n_equiv,
             len(survivors)))
    print("")
    return 1 if survivors else 0


if __name__ == "__main__":
    sys.exit(main())
