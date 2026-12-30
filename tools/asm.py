#!/usr/bin/env python3
"""
asm.py -- a self-contained RV32IM + Zicsr assembler.

The repository deliberately does not depend on a RISC-V GCC toolchain:
this assembler is the only thing standing between the .s files in
tests/asm and the $readmemh images the RTL and the golden-model ISS both
consume. That keeps `make test` runnable on a bare machine with nothing
but Python, Icarus and Yosys.

Usage
    asm.py input.s -o build/prog          # writes prog.imem.hex, prog.dmem.hex

Supported
    all 40 RV32I base instructions, the eight RV32M multiply/divide
    instructions, the six Zicsr instructions, the usual pseudo-instructions,
    and the directives
    .text .data .word .half .byte .string .asciz .space .align .globl

Sections are separate address spaces because the core is Harvard:
.text starts at 0 in instruction memory, .data starts at 0 in data
memory. Pseudo-instructions that could assemble to either one or two
words (la, call, li) always emit a fixed size so that label addresses
resolve in a single forward pass.
"""

import argparse
import re
import sys

# ----------------------------------------------------------------------
# register names
# ----------------------------------------------------------------------
ABI = {
    "zero": 0, "ra": 1, "sp": 2, "gp": 3, "tp": 4,
    "t0": 5, "t1": 6, "t2": 7,
    "s0": 8, "fp": 8, "s1": 9,
    "a0": 10, "a1": 11, "a2": 12, "a3": 13,
    "a4": 14, "a5": 15, "a6": 16, "a7": 17,
    "s2": 18, "s3": 19, "s4": 20, "s5": 21, "s6": 22,
    "s7": 23, "s8": 24, "s9": 25, "s10": 26, "s11": 27,
    "t3": 28, "t4": 29, "t5": 30, "t6": 31,
}

CSR_NAMES = {
    "mscratch": 0x340, "mtvec": 0x305,
    "mcycle": 0xB00, "mcycleh": 0xB80,
    "minstret": 0xB02, "minstreth": 0xB82,
    "mhartid": 0xF14,
    "cycle": 0xB00, "instret": 0xB02,
}


class AsmError(Exception):
    pass


def reg(tok):
    t = tok.strip().lower()
    if t in ABI:
        return ABI[t]
    m = re.fullmatch(r"x(\d+)", t)
    if m and 0 <= int(m.group(1)) < 32:
        return int(m.group(1))
    raise AsmError("bad register %r" % tok)


# ----------------------------------------------------------------------
# instruction field encoders
# ----------------------------------------------------------------------
def _chk(val, bits, signed=True):
    if signed:
        lo, hi = -(1 << (bits - 1)), (1 << (bits - 1)) - 1
    else:
        lo, hi = 0, (1 << bits) - 1
    if not lo <= val <= hi:
        raise AsmError("immediate %d does not fit in %d bits" % (val, bits))
    return val & ((1 << bits) - 1)


def enc_r(f7, rs2, rs1, f3, rd, op):
    return (f7 << 25) | (rs2 << 20) | (rs1 << 15) | (f3 << 12) | (rd << 7) | op


def enc_i(imm, rs1, f3, rd, op):
    return (_chk(imm, 12) << 20) | (rs1 << 15) | (f3 << 12) | (rd << 7) | op


def enc_ish(imm, rs1, f3, rd, op, f7):
    if not 0 <= imm < 32:
        raise AsmError("shift amount %d out of range" % imm)
    return (f7 << 25) | (imm << 20) | (rs1 << 15) | (f3 << 12) | (rd << 7) | op


def enc_s(imm, rs2, rs1, f3, op):
    i = _chk(imm, 12)
    return ((i >> 5) << 25) | (rs2 << 20) | (rs1 << 15) | (f3 << 12) | ((i & 0x1F) << 7) | op


def enc_b(imm, rs2, rs1, f3, op):
    if imm & 1:
        raise AsmError("branch target %d is not 2-byte aligned" % imm)
    i = _chk(imm, 13)
    return (((i >> 12) & 1) << 31) | (((i >> 5) & 0x3F) << 25) | (rs2 << 20) | \
           (rs1 << 15) | (f3 << 12) | (((i >> 1) & 0xF) << 8) | (((i >> 11) & 1) << 7) | op


def enc_csr(csr, src, f3, rd):
    # The CSR address occupies the I-immediate field but is *unsigned*,
    # so anything at or above 0x800 (mcycle, mhartid, ...) must not go
    # through the signed immediate check.
    if not 0 <= csr <= 0xFFF:
        raise AsmError("CSR address %#x out of range" % csr)
    return (csr << 20) | ((src & 0x1F) << 15) | (f3 << 12) | (rd << 7) | OP_SYS


def enc_u(imm, rd, op):
    return ((imm & 0xFFFFF) << 12) | (rd << 7) | op


def enc_j(imm, rd, op):
    if imm & 1:
        raise AsmError("jump target %d is not 2-byte aligned" % imm)
    i = _chk(imm, 21)
    return (((i >> 20) & 1) << 31) | (((i >> 1) & 0x3FF) << 21) | (((i >> 11) & 1) << 20) | \
           (((i >> 12) & 0xFF) << 12) | (rd << 7) | op


# ----------------------------------------------------------------------
# instruction tables
# ----------------------------------------------------------------------
R_OPS = {  # name: (funct7, funct3)
    "add": (0x00, 0), "sub": (0x20, 0), "sll": (0x00, 1), "slt": (0x00, 2),
    "sltu": (0x00, 3), "xor": (0x00, 4), "srl": (0x00, 5), "sra": (0x20, 5),
    "or": (0x00, 6), "and": (0x00, 7),
    # RV32M -- same R-type shape, distinguished only by funct7 = 0x01
    "mul": (0x01, 0), "mulh": (0x01, 1), "mulhsu": (0x01, 2),
    "mulhu": (0x01, 3), "div": (0x01, 4), "divu": (0x01, 5),
    "rem": (0x01, 6), "remu": (0x01, 7),
}
I_OPS = {"addi": 0, "slti": 2, "sltiu": 3, "xori": 4, "ori": 6, "andi": 7}
ISH_OPS = {"slli": (1, 0x00), "srli": (5, 0x00), "srai": (5, 0x20)}
LOADS = {"lb": 0, "lh": 1, "lw": 2, "lbu": 4, "lhu": 5}
STORES = {"sb": 0, "sh": 1, "sw": 2}
BRANCHES = {"beq": 0, "bne": 1, "blt": 4, "bge": 5, "bltu": 6, "bgeu": 7}
CSR_OPS = {"csrrw": 1, "csrrs": 2, "csrrc": 3,
           "csrrwi": 5, "csrrsi": 6, "csrrci": 7}

# Encoders index operand lists directly; validate their supported forms
# first so extra operands or a trailing comma cannot silently disappear.
OPERAND_COUNTS = {
    **dict.fromkeys((*R_OPS, *I_OPS, *ISH_OPS, *BRANCHES, *CSR_OPS,
                     "bgt", "ble", "bgtu", "bleu"), (3,)),
    **dict.fromkeys((*LOADS, *STORES, "lui", "auipc", "mv", "not",
                     "neg", "seqz", "snez", "sltz", "sgtz", "beqz",
                     "bnez", "blez", "bgez", "bltz", "bgtz", "li", "la",
                     "csrr", "csrw", "csrs", "csrc", "csrwi", "csrsi",
                     "csrci"), (2,)),
    **dict.fromkeys(("j", "jr", "call"), (1,)),
    **dict.fromkeys(("nop", "ret", "ecall", "ebreak", "fence.i"), (0,)),
    "jal": (1, 2),
    "jalr": (1, 2, 3),
    "fence": (0, 2),
}

OP_R, OP_I, OP_LD, OP_ST, OP_BR = 0x33, 0x13, 0x03, 0x23, 0x63
OP_JAL, OP_JALR, OP_LUI, OP_AUIPC, OP_SYS = 0x6F, 0x67, 0x37, 0x17, 0x73


def split_ops(rest):
    """Split an operand list on commas that are not inside parentheses."""
    out, depth, cur = [], 0, ""
    for ch in rest:
        if ch == "(":
            depth += 1
        elif ch == ")":
            depth -= 1
        if ch == "," and depth == 0:
            out.append(cur.strip())
            cur = ""
        else:
            cur += ch
    if cur.strip():
        out.append(cur.strip())
    return out


MEM_RE = re.compile(r"^(.*?)\s*\(\s*([^()]+?)\s*\)$")


def parse_mem(tok):
    """`off(rs1)` -> (offset_expr, rs1). A bare register means offset 0."""
    m = MEM_RE.match(tok)
    if m:
        off = m.group(1).strip() or "0"
        return off, reg(m.group(2))
    return "0", reg(tok)


# ----------------------------------------------------------------------
# assembler
# ----------------------------------------------------------------------
class Assembler:
    # pseudo-instructions and how many 4-byte words each always occupies
    PSEUDO_SIZE = {
        "nop": 1, "mv": 1, "not": 1, "neg": 1, "seqz": 1, "snez": 1,
        "sltz": 1, "sgtz": 1, "j": 1, "jr": 1, "ret": 1,
        "beqz": 1, "bnez": 1, "blez": 1, "bgez": 1, "bltz": 1, "bgtz": 1,
        "bgt": 1, "ble": 1, "bgtu": 1, "bleu": 1,
        "csrr": 1, "csrw": 1, "csrs": 1, "csrc": 1,
        "csrwi": 1, "csrsi": 1, "csrci": 1,
        "la": 2, "call": 2,
    }

    def __init__(self):
        self.labels = {}
        self.text = []      # list of (addr, mnemonic, operands, lineno)
        self.data = bytearray()
        self.equ = {}

    # -- expression evaluation ------------------------------------------
    def value(self, expr, pc=None):
        expr = expr.strip()
        if not expr:
            return 0
        # %hi(sym) / %lo(sym)
        m = re.fullmatch(r"%(hi|lo)\s*\(\s*(.+?)\s*\)", expr)
        if m:
            v = self.value(m.group(2), pc)
            if m.group(1) == "hi":
                return ((v + 0x800) >> 12) & 0xFFFFF
            lo = v & 0xFFF
            return lo - 0x1000 if lo & 0x800 else lo
        try:
            return int(expr, 0)
        except ValueError:
            pass
        if expr == ".":
            if pc is None:
                raise AsmError("'.' used outside the text section")
            return pc
        # symbol [+/- constant]
        m = re.fullmatch(r"([A-Za-z_.$][\w.$]*)\s*([+-])\s*(.+)", expr)
        if m:
            base = self.value(m.group(1), pc)
            off = self.value(m.group(3), pc)
            return base + off if m.group(2) == "+" else base - off
        if expr in self.equ:
            return self.equ[expr]
        if expr in self.labels:
            return self.labels[expr]
        raise AsmError("undefined symbol %r" % expr)

    # -- pass 1: place labels, collect text and data --------------------
    def pass1(self, src):
        section = "text"
        pc = 0
        for lineno, raw in enumerate(src.splitlines(), 1):
            line = re.sub(r"(#|//).*$", "", raw)
            # strip ';' comments but keep them out of .string literals
            if '"' not in line:
                line = re.sub(r";.*$", "", line)
            line = line.strip()
            while line:
                m = re.match(r"^([A-Za-z_.$][\w.$]*)\s*:", line)
                if not m:
                    break
                name = m.group(1)
                if name in self.labels:
                    raise AsmError("line %d: duplicate label %r" % (lineno, name))
                self.labels[name] = pc if section == "text" else len(self.data)
                line = line[m.end():].strip()
            if not line:
                continue

            parts = line.split(None, 1)
            op = parts[0].lower()
            rest = parts[1].strip() if len(parts) > 1 else ""

            try:
                if op in (".text", ".data"):
                    section = op[1:]
                elif op == ".globl" or op == ".global" or op == ".align":
                    if op == ".align" and section == "data":
                        n = 1 << int(rest, 0)
                        while len(self.data) % n:
                            self.data.append(0)
                elif op == ".equ" or op == ".set":
                    name, val = split_ops(rest)
                    self.equ[name.strip()] = self.value(val)
                elif op == ".word" and section == "text":
                    # a raw instruction word: the only way to place an
                    # encoding the assembler has no mnemonic for, which
                    # is how the illegal-instruction tests are written
                    self.text.append((pc, op, rest, lineno))
                    pc += 4
                elif op in (".word", ".half", ".byte"):
                    width = {".word": 4, ".half": 2, ".byte": 1}[op]
                    for item in split_ops(rest):
                        self.data += b"\x00" * width  # placeholder, filled in pass 2
                        self._pending.append((len(self.data) - width, width, item))
                elif op in (".string", ".asciz", ".ascii"):
                    lit = rest.strip()
                    if not (lit.startswith('"') and lit.endswith('"')):
                        raise AsmError("bad string literal")
                    body = lit[1:-1]
                    body = (body.replace("\\n", "\n").replace("\\t", "\t")
                                .replace("\\0", "\0").replace('\\"', '"')
                                .replace("\\\\", "\\"))
                    self.data += body.encode("latin-1")
                    if op != ".ascii":
                        self.data.append(0)
                elif op == ".space" or op == ".zero":
                    self.data += b"\x00" * self.value(rest)
                elif op.startswith("."):
                    raise AsmError("unknown directive %r" % op)
                else:
                    if section != "text":
                        raise AsmError("instruction %r outside .text" % op)
                    self.text.append((pc, op, rest, lineno))
                    pc += 4 * self.size_of(op)
            except AsmError as e:
                raise AsmError("line %d: %s" % (lineno, e))
        return pc

    def size_of(self, op):
        if op in self.PSEUDO_SIZE:
            return self.PSEUDO_SIZE[op]
        if op == "li":
            return 2      # always lui+addi so that pass 1 sizing is exact
        return 1

    # -- pass 2: encode --------------------------------------------------
    def pass2(self):
        words = []
        for pc, op, rest, lineno in self.text:
            try:
                out = self.encode(pc, op, rest)
            except AsmError as e:
                raise AsmError("line %d: %s" % (lineno, e))
            except Exception as e:                      # noqa: BLE001
                raise AsmError("line %d: %s: %s" % (lineno, op, e))
            expect = self.size_of(op)
            if len(out) != expect:
                raise AsmError("line %d: %r produced %d words, expected %d"
                               % (lineno, op, len(out), expect))
            words.extend(out)

        # patch data-section initialisers now that all labels are known
        for off, width, expr in self._pending:
            v = self.value(expr) & ((1 << (8 * width)) - 1)
            for i in range(width):
                self.data[off + i] = (v >> (8 * i)) & 0xFF
        return words

    def encode(self, pc, op, rest):
        o = split_ops(rest)
        allowed = OPERAND_COUNTS.get(op)
        if allowed is not None and (len(o) not in allowed or
                                    rest.rstrip().endswith(",") or
                                    any(not operand for operand in o)):
            raise AsmError("%s expects %s operand(s)" %
                           (op, " or ".join(str(n) for n in allowed)))

        # ---------------- pseudo-instructions ----------------
        if op == "nop":
            return [enc_i(0, 0, 0, 0, OP_I)]
        if op == "mv":
            return [enc_i(0, reg(o[1]), 0, reg(o[0]), OP_I)]
        if op == "not":
            return [enc_i(-1, reg(o[1]), 4, reg(o[0]), OP_I)]
        if op == "neg":
            return [enc_r(0x20, reg(o[1]), 0, 0, reg(o[0]), OP_R)]
        if op == "seqz":
            return [enc_i(1, reg(o[1]), 3, reg(o[0]), OP_I)]
        if op == "snez":
            return [enc_r(0x00, reg(o[1]), 0, 3, reg(o[0]), OP_R)]
        if op == "sltz":
            return [enc_r(0x00, 0, reg(o[1]), 2, reg(o[0]), OP_R)]
        if op == "sgtz":
            return [enc_r(0x00, reg(o[1]), 0, 2, reg(o[0]), OP_R)]
        if op == "j":
            return [enc_j(self.value(o[0], pc) - pc, 0, OP_JAL)]
        if op == "jr":
            return [enc_i(0, reg(o[0]), 0, 0, OP_JALR)]
        if op == "ret":
            return [enc_i(0, 1, 0, 0, OP_JALR)]
        if op in ("beqz", "bnez", "blez", "bgez", "bltz", "bgtz"):
            f3 = {"beqz": 0, "bnez": 1, "blez": 5, "bgez": 5,
                  "bltz": 4, "bgtz": 4}[op]
            r = reg(o[0])
            off = self.value(o[1], pc) - pc
            # blez/bgtz put x0 in rs1 and the operand in rs2; the others
            # keep the operand in rs1 and compare against x0.
            if op in ("blez", "bgtz"):
                return [enc_b(off, r, 0, f3, OP_BR)]
            return [enc_b(off, 0, r, f3, OP_BR)]
        if op in ("bgt", "ble", "bgtu", "bleu"):
            f3 = {"bgt": 4, "ble": 5, "bgtu": 6, "bleu": 7}[op]
            # operands swap: bgt a,b -> blt b,a
            return [enc_b(self.value(o[2], pc) - pc, reg(o[0]), reg(o[1]), f3, OP_BR)]
        if op in ("li", "la"):
            # lui carries bits 31:12 rounded up, addi carries the signed
            # low 12 bits back down, so the pair reconstructs v exactly.
            rd = reg(o[0])
            v = self.value(o[1], pc)
            hi = ((v + 0x800) >> 12) & 0xFFFFF
            lo = ((v + 0x800) & 0xFFF) - 0x800
            return [enc_u(hi, rd, OP_LUI), enc_i(lo, rd, 0, rd, OP_I)]
        if op == "call":
            off = self.value(o[0], pc) - pc
            hi = ((off + 0x800) >> 12) & 0xFFFFF
            lo = ((off + 0x800) & 0xFFF) - 0x800
            return [enc_u(hi, 1, OP_AUIPC), enc_i(lo, 1, 0, 1, OP_JALR)]
        if op in ("csrr", "csrw", "csrs", "csrc", "csrwi", "csrsi", "csrci"):
            if op == "csrr":
                return [enc_csr(self.csr(o[1]), 0, 2, reg(o[0]))]
            f3 = {"csrw": 1, "csrs": 2, "csrc": 3,
                  "csrwi": 5, "csrsi": 6, "csrci": 7}[op]
            src = self.value(o[1]) if op.endswith("i") else reg(o[1])
            return [enc_csr(self.csr(o[0]), src, f3, 0)]

        # ---------------- real instructions ----------------
        if op in R_OPS:
            f7, f3 = R_OPS[op]
            return [enc_r(f7, reg(o[2]), reg(o[1]), f3, reg(o[0]), OP_R)]
        if op in I_OPS:
            return [enc_i(self.value(o[2], pc), reg(o[1]), I_OPS[op], reg(o[0]), OP_I)]
        if op in ISH_OPS:
            f3, f7 = ISH_OPS[op]
            return [enc_ish(self.value(o[2], pc), reg(o[1]), f3, reg(o[0]), OP_I, f7)]
        if op in LOADS:
            off, rs1 = parse_mem(o[1])
            return [enc_i(self.value(off, pc), rs1, LOADS[op], reg(o[0]), OP_LD)]
        if op in STORES:
            off, rs1 = parse_mem(o[1])
            return [enc_s(self.value(off, pc), reg(o[0]), rs1, STORES[op], OP_ST)]
        if op in BRANCHES:
            return [enc_b(self.value(o[2], pc) - pc, reg(o[1]), reg(o[0]),
                          BRANCHES[op], OP_BR)]
        if op == "lui":
            return [enc_u(self.value(o[1], pc) & 0xFFFFF, reg(o[0]), OP_LUI)]
        if op == "auipc":
            return [enc_u(self.value(o[1], pc) & 0xFFFFF, reg(o[0]), OP_AUIPC)]
        if op == "jal":
            if len(o) == 1:
                return [enc_j(self.value(o[0], pc) - pc, 1, OP_JAL)]
            return [enc_j(self.value(o[1], pc) - pc, reg(o[0]), OP_JAL)]
        if op == "jalr":
            if len(o) == 1:
                return [enc_i(0, reg(o[0]), 0, 1, OP_JALR)]
            if len(o) == 2:
                off, rs1 = parse_mem(o[1])
                return [enc_i(self.value(off, pc), rs1, 0, reg(o[0]), OP_JALR)]
            return [enc_i(self.value(o[2], pc), reg(o[1]), 0, reg(o[0]), OP_JALR)]
        if op == "ecall":
            return [enc_i(0, 0, 0, 0, OP_SYS)]
        if op == "ebreak":
            return [enc_i(1, 0, 0, 0, OP_SYS)]
        if op in ("fence", "fence.i"):
            return [enc_i(0, 0, 0 if op == "fence" else 1, 0, 0x0F)]
        if op in CSR_OPS:
            f3 = CSR_OPS[op]
            src = self.value(o[2]) if op.endswith("i") else reg(o[2])
            return [enc_csr(self.csr(o[1]), src, f3, reg(o[0]))]
        if op == ".word":
            return [self.value(rest, pc) & 0xFFFFFFFF]

        raise AsmError("unknown instruction %r" % op)

    def csr(self, tok):
        t = tok.strip().lower()
        if t in CSR_NAMES:
            return CSR_NAMES[t]
        return self.value(tok) & 0xFFF

    # -- driver ----------------------------------------------------------
    def assemble(self, src):
        self._pending = []
        self.pass1(src)
        words = self.pass2()
        return words, bytes(self.data)


def data_to_words(blob):
    pad = (-len(blob)) % 4
    blob = blob + b"\x00" * pad
    return [int.from_bytes(blob[i:i + 4], "little") for i in range(0, len(blob), 4)]


def write_hex(path, words, pad_to=0, fill=0):
    # Padding the image out to the full array size is what keeps
    # $readmemh from warning about a short file on every run.
    words = list(words) + [fill] * max(0, pad_to - len(words))
    with open(path, "w") as f:
        for w in words:
            f.write("%08x\n" % (w & 0xFFFFFFFF))


def main():
    ap = argparse.ArgumentParser(description="RV32IM assembler for the Cascade core")
    ap.add_argument("source")
    ap.add_argument("-o", "--out", required=True,
                    help="output prefix; writes <prefix>.imem.hex and <prefix>.dmem.hex")
    ap.add_argument("--imem-words", type=int, default=0,
                    help="pad the instruction image to this many words (NOP fill)")
    ap.add_argument("--dmem-words", type=int, default=0,
                    help="pad the data image to this many words (zero fill)")
    ap.add_argument("--listing", action="store_true", help="print a disassembly listing")
    args = ap.parse_args()

    with open(args.source) as f:
        src = f.read()

    asm = Assembler()
    try:
        words, data = asm.assemble(src)
    except AsmError as e:
        sys.stderr.write("%s: %s\n" % (args.source, e))
        return 1

    if args.imem_words and len(words) > args.imem_words:
        sys.stderr.write("%s: program is %d words, instruction memory holds %d\n"
                         % (args.source, len(words), args.imem_words))
        return 1

    write_hex(args.out + ".imem.hex", words, args.imem_words, 0x00000013)
    write_hex(args.out + ".dmem.hex", data_to_words(data), args.dmem_words, 0)

    if args.listing:
        for i, w in enumerate(words):
            print("%08x: %08x" % (i * 4, w))
    return 0


if __name__ == "__main__":
    sys.exit(main())
