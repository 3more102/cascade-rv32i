#!/usr/bin/env python3
"""
runtests.py -- the regression driver.

For every program it does the same four things:

    assemble  ->  run the golden model  ->  run the RTL  ->  diff the logs

A test only passes if the program's own verdict register is zero *and*
the hardware's commit log is identical to the model's. Programs marked
`COSIM: no` in a comment skip the model and are judged on their verdict
alone -- see tests/asm/11_perf.s for the one case where that is
unavoidable.

    runtests.py                     # directed tests
    runtests.py --random 30         # plus 30 random programs
    runtests.py --only 06_hazard    # one test, keeping its build output
"""

import argparse
import os
import re
import shutil
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)

IMEM_WORDS = 1024
DMEM_WORDS = 1024

RE_RETIRED = re.compile(r"retired\s*:\s*(\d+)")
RE_CYCLES = re.compile(r"cycles\s*:\s*(\d+)")
RE_PASS = re.compile(r"RESULT\s*:\s*PASS")


class Result:
    def __init__(self, name):
        self.name = name
        self.ok = False
        self.retired = 0
        self.cycles = 0
        self.cosim = "-"
        self.detail = ""

    @property
    def cpi(self):
        return (self.cycles / self.retired) if self.retired else 0.0


def run(cmd, **kw):
    return subprocess.run(cmd, capture_output=True, text=True, **kw)


def find_simcells():
    """Locate the Yosys cell models the gate-level netlist instantiates."""
    cands = []
    try:
        r = run(["yosys-config", "--datdir"])
        if r.returncode == 0 and r.stdout.strip():
            cands.append(os.path.join(r.stdout.strip(), "simcells.v"))
    except OSError:
        pass                                  # yosys-config is optional
    yosys = shutil.which("yosys")
    if yosys:
        cands.append(os.path.join(os.path.dirname(yosys), "..",
                                  "share", "yosys", "simcells.v"))
    cands += ["/usr/share/yosys/simcells.v",
              "/usr/local/share/yosys/simcells.v"]
    for c in cands:
        if os.path.exists(c):
            return os.path.normpath(c)
    raise SystemExit("cannot find yosys simcells.v -- is yosys installed?")


def build_sim(build_dir, verbose, rtl_dir, gate_netlist=None):
    """Compile the testbench against either the RTL or a gate netlist.

    The gate build swaps the behavioural cascade_core for the flattened
    netlist yosys wrote and keeps everything else, which works because
    cascade_soc binds the core by module name.
    """
    if gate_netlist:
        sim = os.path.join(build_dir, "sim_gate")
        srcs = [gate_netlist, find_simcells()] + [
            os.path.join(rtl_dir, f)
            for f in ("cascade_soc.v", "imem.v", "dmem.v")
        ]
    else:
        sim = os.path.join(build_dir, "sim_cascade")
        srcs = sorted(
            os.path.join(rtl_dir, f)
            for f in os.listdir(rtl_dir)
            if f.endswith(".v")
        )
    cmd = ["iverilog", "-g2005", "-DCASCADE_TRACE",
           "-I", rtl_dir, "-o", sim,
           os.path.join(ROOT, "tb", "tb_cascade.v")] + srcs
    if not gate_netlist:
        cmd.insert(2, "-Wall")
    r = run(cmd)
    if r.returncode != 0:
        sys.stderr.write(r.stdout + r.stderr)
        raise SystemExit("iverilog failed")
    if verbose and (r.stdout or r.stderr):
        sys.stderr.write(r.stdout + r.stderr)
    return sim


def unit_tests(build_dir, verbose, rtl_dir):
    """Compile and run the standalone module testbenches."""
    out = []
    for tb, extra in (
        ("tb_alu.v", ["alu.v"]),
        ("tb_regfile.v", ["regfile.v"]),
        ("tb_halt_side_effects.v", sorted(f for f in os.listdir(rtl_dir) if f.endswith(".v"))),
    ):
        name = tb[:-2]
        exe = os.path.join(build_dir, name)
        cmd = ["iverilog", "-g2005", "-Wall",
               "-I", rtl_dir, "-s", name, "-o", exe,
               os.path.join(ROOT, "tb", tb)] + \
              [os.path.join(rtl_dir, e) for e in extra]
        r = run(cmd)
        res = Result(name)
        if r.returncode != 0:
            res.detail = "compile failed"
            out.append(res)
            continue
        r = run([exe])
        res.ok = ("PASS" in r.stdout) and ("FAIL" not in r.stdout)
        if not res.ok:
            res.detail = (r.stdout + r.stderr).strip().splitlines()[-1:] or [""]
            res.detail = res.detail[0]
        if verbose:
            sys.stdout.write(r.stdout)
        out.append(res)
    return out


def wants_cosim(path):
    with open(path) as f:
        return "COSIM: no" not in f.read()


def run_program(sim, src, name, build_dir, cosim, timeout, verbose, vcd):
    res = Result(name)
    prefix = os.path.join(build_dir, name)

    r = run(["python3", os.path.join(HERE, "asm.py"), src, "-o", prefix,
             "--imem-words", str(IMEM_WORDS), "--dmem-words", str(DMEM_WORDS)])
    if r.returncode != 0:
        res.detail = "assembler: " + (r.stderr.strip().splitlines() or [""])[-1]
        return res

    cmd = [sim, "+IMEM=%s.imem.hex" % prefix, "+DMEM=%s.dmem.hex" % prefix,
           "+TRACE=%s.rtl.log" % prefix, "+TIMEOUT=%d" % timeout]
    if vcd:
        cmd.append("+VCD=%s.vcd" % prefix)
    r = run(cmd)
    text = r.stdout + r.stderr
    if verbose:
        sys.stdout.write(text)

    m = RE_RETIRED.search(text)
    if m:
        res.retired = int(m.group(1))
    m = RE_CYCLES.search(text)
    if m:
        res.cycles = int(m.group(1))

    if not RE_PASS.search(text):
        for line in text.splitlines():
            if line.startswith("ERROR") or "FAIL" in line:
                res.detail = line.strip()
                break
        else:
            res.detail = "no verdict from the testbench"
        return res

    if not cosim:
        res.ok = True
        res.cosim = "skipped"
        return res

    r = run(["python3", os.path.join(HERE, "iss.py"),
             "%s.imem.hex" % prefix, "--dmem-hex", "%s.dmem.hex" % prefix,
             "--imem-words", str(IMEM_WORDS), "--dmem-words", str(DMEM_WORDS),
             "--trace", "%s.ref.log" % prefix, "--quiet"])
    if r.returncode != 0 and not os.path.exists("%s.ref.log" % prefix):
        res.detail = "model: " + (r.stderr.strip().splitlines() or [""])[-1]
        return res

    r = run(["python3", os.path.join(HERE, "cmptrace.py"),
             "%s.rtl.log" % prefix, "%s.ref.log" % prefix, "--name", name])
    if r.returncode != 0:
        res.detail = "cosim divergence"
        res.cosim = "MISMATCH"
        sys.stdout.write("\n" + r.stdout)
        return res

    res.ok = True
    res.cosim = "match"
    return res


def main():
    ap = argparse.ArgumentParser(description="Cascade regression driver")
    ap.add_argument("--build", default=os.path.join(ROOT, "build"))
    ap.add_argument("--rtl", default=os.path.join(ROOT, "rtl"),
                    help="RTL directory to compile (tools/mutate.py points this "
                         "at a mutated copy)")
    ap.add_argument("--tests", default=os.path.join(ROOT, "tests", "asm"))
    ap.add_argument("--random", type=int, default=0,
                    help="also run N constrained-random programs")
    ap.add_argument("--random-instrs", type=int, default=300)
    ap.add_argument("--seed0", type=int, default=1)
    ap.add_argument("--only", help="run just the test whose name contains this")
    ap.add_argument("--timeout", type=int, default=200000)
    ap.add_argument("--gate", nargs="?", const=os.path.join(ROOT, "build",
                                                            "cascade_core_gates.v"),
                    help="run against the synthesised gate netlist instead of "
                         "the RTL (default: build/cascade_core_gates.v)")
    ap.add_argument("--vcd", action="store_true", help="dump waveforms")
    ap.add_argument("--verbose", action="store_true")
    ap.add_argument("--no-unit", action="store_true")
    args = ap.parse_args()

    os.makedirs(args.build, exist_ok=True)
    if args.gate and not os.path.exists(args.gate):
        raise SystemExit("no gate netlist at %s -- run `make synth` first"
                         % args.gate)
    sim = build_sim(args.build, args.verbose, args.rtl, args.gate)
    if args.gate:
        print("  (running against the gate netlist %s)" % args.gate)

    results = []
    if not args.no_unit and not args.only and not args.gate:
        results += unit_tests(args.build, args.verbose, args.rtl)

    srcs = sorted(f for f in os.listdir(args.tests) if f.endswith(".s"))
    for f in srcs:
        name = f[:-2]
        if args.only and args.only not in name:
            continue
        path = os.path.join(args.tests, f)
        results.append(run_program(sim, path, name, args.build,
                                   wants_cosim(path), args.timeout,
                                   args.verbose, args.vcd))

    for i in range(args.random):
        seed = args.seed0 + i
        name = "rand_%04d" % seed
        if args.only and args.only not in name:
            continue
        src = os.path.join(args.build, name + ".s")
        r = run(["python3", os.path.join(HERE, "randgen.py"),
                 "--seed", str(seed), "--instrs", str(args.random_instrs),
                 "-o", src])
        if r.returncode != 0:
            res = Result(name)
            res.detail = "generator failed"
            results.append(res)
            continue
        results.append(run_program(sim, src, name, args.build, True,
                                   args.timeout, args.verbose, args.vcd))

    #---------------- report ----------------
    print("")
    print("  %-18s %-6s %9s %9s %7s  %s"
          % ("test", "result", "retired", "cycles", "CPI", "cosim"))
    print("  " + "-" * 66)
    total_r = total_c = 0
    for r in results:
        if r.retired:
            print("  %-18s %-6s %9d %9d %7.3f  %s"
                  % (r.name, "PASS" if r.ok else "FAIL",
                     r.retired, r.cycles, r.cpi, r.cosim))
            total_r += r.retired
            total_c += r.cycles
        else:
            print("  %-18s %-6s %9s %9s %7s  %s"
                  % (r.name, "PASS" if r.ok else "FAIL", "-", "-", "-", r.cosim))
        if r.detail:
            print("        %s" % r.detail)
    print("  " + "-" * 66)

    failed = [r for r in results if not r.ok]
    if total_r:
        print("  aggregate: %d instructions in %d cycles, CPI %.3f"
              % (total_r, total_c, total_c / total_r))
    print("  %d/%d passed" % (len(results) - len(failed), len(results)))
    print("")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
