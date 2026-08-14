#!/usr/bin/env python3
"""
check_m_semantics.py -- is the golden model itself right about RV32M?

Commit-log co-simulation proves the RTL and `iss.py` agree. It does not
prove either is correct. For most of RV32I that gap is narrow, because
the directed tests pin the values by hand. RV32M is where it stops being
narrow:

  * DIV truncates toward zero; Python's `//` floors. They differ on
    every negative quotient.
  * REM takes the *dividend's* sign; Python's `%` takes the divisor's.
  * DIV by zero is -1, REM by zero is the dividend, and DIV(-2^31, -1)
    is -2^31 -- three defined results that no host language produces.

Writing the same off-by-a-sign into `iss.py` and `mul_div.v` would leave
the whole regression green. So this checks the model against a second,
independent derivation: `math.trunc` and `math.fmod` applied to the
mathematical quotient, which is a different code path from the model's
own magnitude-and-sign-fixup, plus the three edge rules stated directly
from the specification.

Exhaustive over every ordered pair of corner values, then random.

    check_m_semantics.py --random 3000
"""

import argparse
import math
import random
import sys

sys.path.insert(0, __file__.rsplit("/", 1)[0] if "/" in __file__ else ".")

import iss

MASK = 0xFFFFFFFF
INT_MIN = -(1 << 31)

# Values where the sign handling and the operand extension change
# behaviour. Everything else is interpolation between these.
CORNERS = [0, 1, -1, 2, -2, 3, -3, 7, INT_MIN, INT_MIN + 1,
           (1 << 31) - 1, -((1 << 31) - 1), 0x5A5A5A5A]

OPS = ["mul", "mulh", "mulhsu", "mulhu", "div", "divu", "rem", "remu"]

# funct3 for each, all under funct7 = 0000001, opcode 0110011
F3 = {"mul": 0, "mulh": 1, "mulhsu": 2, "mulhu": 3,
      "div": 4, "divu": 5, "rem": 6, "remu": 7}


def u32(v):
    return v & MASK


def s32(v):
    v &= MASK
    return v - (1 << 32) if v & 0x80000000 else v


def expected(op, a_u, b_u):
    """The spec's answer, derived without reusing the model's method."""
    a_s, b_s = s32(a_u), s32(b_u)

    if op == "mul":
        return u32(a_s * b_s)
    if op == "mulh":
        return u32((a_s * b_s) >> 32)
    if op == "mulhsu":
        return u32((a_s * b_u) >> 32)
    if op == "mulhu":
        return u32((a_u * b_u) >> 32)

    # --- divides: the three special cases come straight from the spec ---
    if op == "div":
        if b_s == 0:
            return MASK                       # all ones
        if a_s == INT_MIN and b_s == -1:
            return u32(INT_MIN)               # signed overflow
        return u32(math.trunc(a_s / b_s) if abs(a_s) < 2**52
                   else _trunc_div(a_s, b_s))
    if op == "divu":
        if b_u == 0:
            return MASK
        return u32(a_u // b_u)                # both non-negative: no trap
    if op == "rem":
        if b_s == 0:
            return u32(a_s)                   # remainder is the dividend
        if a_s == INT_MIN and b_s == -1:
            return 0
        return u32(int(math.fmod(a_s, b_s)))
    if op == "remu":
        if b_u == 0:
            return a_u
        return u32(a_u % b_u)
    raise AssertionError(op)


def _trunc_div(a, b):
    """Exact truncating division for magnitudes past float precision."""
    q = abs(a) // abs(b)
    return -q if (a < 0) != (b < 0) else q


def encode(op, rd, rs1, rs2):
    return ((1 << 25) | (rs2 << 20) | (rs1 << 15) |
            (F3[op] << 12) | (rd << 7) | 0x33)


def model(op, a_u, b_u):
    """Run one instruction through iss.py and read back rd."""
    m = iss.ISS([encode(op, 3, 1, 2)] + [0] * 8, 16)
    m.regs[1] = a_u
    m.regs[2] = b_u
    m.step()
    return m.regs[3] & MASK


def main():
    ap = argparse.ArgumentParser(
        description="validate iss.py's RV32M semantics independently")
    ap.add_argument("--random", type=int, default=3000,
                    help="random operand pairs per operation")
    ap.add_argument("--seed", type=int, default=1)
    args = ap.parse_args()

    rng = random.Random(args.seed)
    pairs = [(u32(a), u32(b)) for a in CORNERS for b in CORNERS]
    pairs += [(rng.getrandbits(32), rng.getrandbits(32))
              for _ in range(args.random)]

    checked = 0
    bad = []
    for op in OPS:
        for a_u, b_u in pairs:
            want = expected(op, a_u, b_u)
            got = model(op, a_u, b_u)
            checked += 1
            if got != want:
                bad.append((op, a_u, b_u, want, got))

    print("")
    for op, a, b, want, got in bad[:20]:
        print("  %-7s a=0x%08X b=0x%08X  spec=0x%08X  iss=0x%08X"
              % (op, a, b, want, got))
    print("  %d operand pairs across %d operations: %d checked, %d mismatches"
          % (len(pairs), len(OPS), checked, len(bad)))
    print("")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
