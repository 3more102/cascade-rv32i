#!/usr/bin/env python3
"""
cmptrace.py -- compare an RTL commit log against the golden-model log.

Both files hold one line per retired instruction:

    <pc> <insn> <rd> <rd_wdata> <mem_we> <mem_addr> <mem_wdata> <wstrb>

The comparison stops at the first divergence and prints the surrounding
window from both logs, which is normally enough to name the guilty
instruction without opening a waveform. The reference may use
`xxxxxxxx` for a register value it cannot predict (such as a cycle
counter). An RTL result must always be fully defined.
"""

import argparse
import re
import sys

FIELDS = ["pc", "insn", "rd", "rd_wdata", "mem_we", "mem_addr", "mem_wdata", "wstrb"]
WIDTHS = [8, 8, 2, 8, 1, 8, 8, 1]
HEX = re.compile(r"[0-9a-fA-F]+")
CONTEXT = 4


def load(path):
    out = []
    with open(path) as f:
        for line in f:
            line = line.strip()
            if line and not line.startswith("#"):
                out.append(line.split())
    return out


def model_wildcard(name, value):
    return name == "rd_wdata" and value.lower() == "xxxxxxxx"


def valid_field(name, value, width, *, reference):
    if reference and model_wildcard(name, value):
        return True
    if name == "mem_we":
        return value in ("0", "1")
    return len(value) == width and HEX.fullmatch(value) is not None


def window(lines, i, tag):
    lo = max(0, i - CONTEXT)
    hi = min(len(lines), i + CONTEXT + 1)
    out = []
    for k in range(lo, hi):
        mark = ">>" if k == i else "  "
        out.append("  %s %s[%5d] %s" % (mark, tag, k, " ".join(lines[k])))
    return out


def main():
    ap = argparse.ArgumentParser(description="commit-log co-simulation checker")
    ap.add_argument("rtl_trace")
    ap.add_argument("ref_trace")
    ap.add_argument("--name", default="")
    args = ap.parse_args()

    rtl = load(args.rtl_trace)
    ref = load(args.ref_trace)
    label = ("[%s] " % args.name) if args.name else ""

    n = min(len(rtl), len(ref))
    for i in range(n):
        if len(rtl[i]) != len(FIELDS) or len(ref[i]) != len(FIELDS):
            print("%sMALFORMED trace line %d" % (label, i))
            return 1
        for fi, (fname, width) in enumerate(zip(FIELDS, WIDTHS)):
            rtl_value, ref_value = rtl[i][fi], ref[i][fi]
            for tag, value, reference in (("RTL", rtl_value, False),
                                          ("REF", ref_value, True)):
                if not valid_field(fname, value, width, reference=reference):
                    print("%sMALFORMED %s trace at retired instruction %d, field '%s': %r"
                          % (label, tag, i, fname, value))
                    return 1
            if not model_wildcard(fname, ref_value) and rtl_value.lower() != ref_value.lower():
                print("%sMISMATCH at retired instruction %d, field '%s'"
                      % (label, i, fname))
                print("    RTL = %s" % rtl[i][fi])
                print("    REF = %s" % ref[i][fi])
                print("  context:")
                for ln in window(rtl, i, "rtl"):
                    print(ln)
                for ln in window(ref, i, "ref"):
                    print(ln)
                return 1

    if len(rtl) != len(ref):
        print("%sLENGTH MISMATCH: RTL retired %d instructions, model retired %d"
              % (label, len(rtl), len(ref)))
        longer, tag = (rtl, "rtl") if len(rtl) > len(ref) else (ref, "ref")
        print("  first extra %s line: %s" % (tag, " ".join(longer[n])))
        return 1

    if not rtl:
        print("%sEMPTY trace -- the program retired nothing" % label)
        return 1

    print("%sMATCH: %d retired instructions identical" % (label, len(rtl)))
    return 0


if __name__ == "__main__":
    sys.exit(main())
