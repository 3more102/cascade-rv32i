#!/usr/bin/env python3
"""
randgen.py -- constrained-random RV32IM program generator.

Directed tests prove that each instruction works. Random programs are
what actually shake out the pipeline: they pack dependent instructions
together at every distance, so forwarding paths, the load-use interlock
and branch flushes get hit in combinations nobody would write by hand.
Every generated program is run against the golden model, so a bug shows
up as a commit-log divergence rather than a silent wrong answer.

Constraints that keep a random program well-behaved:
  * every program terminates -- branches only ever jump forward, and the
    one backward branch per loop is a decrement-to-zero counter on a
    register no other instruction may write
  * data accesses are word-aligned off a reserved base register, so they
    stay inside the data RAM and never wander into the I/O window
  * calls are emitted as matched jal/jalr pairs, so the return address
    is always a real instruction
  * the cycle counter is never read, since a functional model cannot
    predict it

Usage
    randgen.py --seed 7 --instrs 400 -o build/rand7.s
"""

import argparse
import random

# reserved registers
RA, LOOPCTR, MEMBASE = 1, 5, 19

POOL = [2, 3, 4, 6, 7, 8, 9, 11, 12, 13, 14, 15, 16, 17, 18, 20]

R_OPS = ["add", "sub", "sll", "slt", "sltu", "xor", "srl", "sra", "or", "and"]
# RV32M needs no generator constraints at all: division by zero and the
# -2^31 / -1 overflow are both given defined results by the ISA, so any
# operand pair is legal and the model and the RTL must simply agree.
MUL_OPS = ["mul", "mulh", "mulhsu", "mulhu"]
DIV_OPS = ["div", "divu", "rem", "remu"]

# Values worth landing on more often than chance would manage: the
# divider's sign handling and the multiply's operand extension both
# change behaviour exactly here.
CORNERS = [0, 1, -1, 2, -2, 1 << 31, (1 << 31) - 1, -((1 << 31) - 1)]
I_OPS = ["addi", "slti", "sltiu", "xori", "ori", "andi"]
SH_OPS = ["slli", "srli", "srai"]
LOADS = ["lw", "lh", "lhu", "lb", "lbu"]
STORES = ["sw", "sh", "sb"]
BRANCHES = ["beq", "bne", "blt", "bge", "bltu", "bgeu"]
CSRS = ["mscratch", "mtvec"]


class Gen:
    def __init__(self, rng, mem_bytes=256):
        self.rng = rng
        self.lines = []
        self.recent = []          # registers written lately: bias operands here
        self.nlabel = 0
        self.mem_bytes = mem_bytes
        self.pending_funcs = []

    # ---------- helpers ----------
    def label(self, kind):
        self.nlabel += 1
        return "%s_%d" % (kind, self.nlabel)

    def emit(self, text):
        self.lines.append("    " + text)

    def src(self):
        """Pick a source register, biased towards very recent writes so
        that back-to-back dependencies (the interesting case) dominate."""
        r = self.rng.random()
        if self.recent and r < 0.55:
            depth = self.rng.randint(0, min(2, len(self.recent) - 1))
            return self.recent[-1 - depth]
        if r < 0.60:
            return 0
        return self.rng.choice(POOL)

    def dst(self):
        d = self.rng.choice(POOL)
        self.recent.append(d)
        if len(self.recent) > 8:
            self.recent.pop(0)
        return d

    def offset(self, align):
        return self.rng.randrange(0, self.mem_bytes, align)

    # ---------- single instructions ----------
    def arith(self):
        k = self.rng.random()
        if k < 0.40:
            self.emit("%s x%d, x%d, x%d" % (self.rng.choice(R_OPS),
                                            self.dst(), self.src(), self.src()))
        elif k < 0.70:
            self.emit("%s x%d, x%d, %d" % (self.rng.choice(I_OPS),
                                           self.dst(), self.src(),
                                           self.rng.randint(-2048, 2047)))
        elif k < 0.85:
            self.emit("%s x%d, x%d, %d" % (self.rng.choice(SH_OPS),
                                           self.dst(), self.src(),
                                           self.rng.randint(0, 31)))
        elif k < 0.92:
            self.emit("lui x%d, %d" % (self.dst(), self.rng.randint(0, 0xFFFFF)))
        else:
            self.emit("auipc x%d, %d" % (self.dst(), self.rng.randint(0, 0xFF)))

    def mem(self):
        if self.rng.random() < 0.5:
            op = self.rng.choice(LOADS)
            align = {"lw": 4, "lh": 2, "lhu": 2, "lb": 1, "lbu": 1}[op]
            self.emit("%s x%d, %d(x%d)" % (op, self.dst(), self.offset(align), MEMBASE))
        else:
            op = self.rng.choice(STORES)
            align = {"sw": 4, "sh": 2, "sb": 1}[op]
            self.emit("%s x%d, %d(x%d)" % (op, self.src(), self.offset(align), MEMBASE))

    def muldiv(self):
        """An RV32M operation, weighted towards multiplies.

        Divides are emitted less often only because each one holds EX for
        34 cycles; a program made mostly of them would spend its whole
        budget in the divider instead of shaking the pipeline. x0 is
        offered as a divisor deliberately -- divide-by-zero is a defined
        result, not something to steer around.
        """
        if self.rng.random() < 0.65:
            op = self.rng.choice(MUL_OPS)
            b = self.src()
        else:
            op = self.rng.choice(DIV_OPS)
            b = 0 if self.rng.random() < 0.12 else self.src()
        # Corner values are seeded into the pool at reset, but by the
        # middle of a program every register holds some arbitrary computed
        # value. Reloading one here keeps -2^31 and friends turning up all
        # the way through, which is where the sign handling actually lives.
        a = self.src()
        if self.rng.random() < 0.20:
            a = self.dst()
            self.emit("li x%d, %d" % (a, self.rng.choice(CORNERS)))
        self.emit("%s x%d, x%d, x%d" % (op, self.dst(), a, b))

    def fwd_branch(self):
        """A branch that skips 1-4 instructions. Forward only, so the
        program can never loop here regardless of the register values."""
        lab = self.label("skip")
        self.emit("%s x%d, x%d, %s" % (self.rng.choice(BRANCHES),
                                       self.src(), self.src(), lab))
        for _ in range(self.rng.randint(1, 4)):
            self.arith()
        self.lines.append("%s:" % lab)

    def fwd_jump(self):
        lab = self.label("over")
        rd = 0 if self.rng.random() < 0.5 else self.dst()
        self.emit("jal x%d, %s" % (rd, lab))
        for _ in range(self.rng.randint(1, 3)):
            self.arith()
        self.lines.append("%s:" % lab)

    def loop(self):
        lab = self.label("loop")
        self.emit("li x%d, %d" % (LOOPCTR, self.rng.randint(2, 6)))
        self.lines.append("%s:" % lab)
        for _ in range(self.rng.randint(2, 5)):
            self.body_instr(allow_control=False)
        self.emit("addi x%d, x%d, -1" % (LOOPCTR, LOOPCTR))
        self.emit("bne x%d, x0, %s" % (LOOPCTR, lab))

    def call(self):
        name = self.label("func")
        self.emit("jal x%d, %s" % (RA, name))
        body = []
        for _ in range(self.rng.randint(2, 4)):
            saved, self.lines = self.lines, []
            self.body_instr(allow_control=False)
            body += self.lines
            self.lines = saved
        self.pending_funcs.append((name, body))

    def csr(self):
        name = self.rng.choice(CSRS)
        k = self.rng.random()
        if k < 0.4:
            self.emit("csrrw x%d, %s, x%d" % (self.dst(), name, self.src()))
        elif k < 0.7:
            self.emit("csrrs x%d, %s, x%d" % (self.dst(), name, self.src()))
        else:
            self.emit("csrrwi x%d, %s, %d" % (self.dst(), name, self.rng.randint(0, 31)))

    def body_instr(self, allow_control=True):
        k = self.rng.random()
        if k < 0.45:
            self.arith()
        elif k < 0.57:
            self.muldiv()
        elif k < 0.75:
            self.mem()
        elif k < 0.80:
            self.csr()
        elif not allow_control:
            self.arith()
        elif k < 0.92:
            self.fwd_branch()
        elif k < 0.96:
            self.fwd_jump()
        else:
            self.loop()

    # ---------- whole program ----------
    def build(self, n):
        self.lines.append("# generated by tools/randgen.py -- do not edit")
        self.lines.append("    .text")
        self.lines.append("_start:")
        self.emit("li x%d, 0" % MEMBASE)
        for r in POOL:
            if self.rng.random() < 0.30:
                v = self.rng.choice(CORNERS)
            else:
                v = self.rng.randint(-(1 << 31), (1 << 31) - 1)
            self.emit("li x%d, %d" % (r, v))

        emitted = 0
        while emitted < n:
            before = len(self.lines)
            if self.rng.random() < 0.05:
                self.call()
            else:
                self.body_instr()
            emitted += max(1, len(self.lines) - before)

        self.emit("li x10, 0")
        self.emit("ecall")

        for name, body in self.pending_funcs:
            self.lines.append("%s:" % name)
            self.lines += body
            self.lines.append("    jalr x0, x%d, 0" % RA)

        return "\n".join(self.lines) + "\n"


def main():
    ap = argparse.ArgumentParser(description="constrained-random RV32IM generator")
    ap.add_argument("--seed", type=int, required=True)
    ap.add_argument("--instrs", type=int, default=300)
    ap.add_argument("--mem-bytes", type=int, default=256)
    ap.add_argument("-o", "--out", required=True)
    args = ap.parse_args()

    g = Gen(random.Random(args.seed), args.mem_bytes)
    with open(args.out, "w") as f:
        f.write(g.build(args.instrs))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
