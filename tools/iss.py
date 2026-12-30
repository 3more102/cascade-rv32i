#!/usr/bin/env python3
"""
iss.py -- golden-model instruction set simulator for the Cascade core.

This is the reference the RTL is checked against. It executes the same
$readmemh images the hardware boots from and emits a commit log in the
same format the RVFI-style trace port produces, one line per retired
instruction:

    <pc> <insn> <rd> <rd_wdata> <mem_we> <mem_addr> <mem_wdata> <wstrb>

Comparing the two logs line by line is a far stronger check than looking
at the final register file: a divergence is reported at the exact
instruction that caused it, with the architectural state that differs.

`rd` is 00 and `rd_wdata` 00000000 when an instruction writes no
register (including writes to x0, which the ISA discards). Reads of
mcycle emit the wildcard `xxxxxxxx`, because a functional model has no
notion of the pipeline's cycle count -- see cmptrace.py.
"""

import argparse
import sys

MASK = 0xFFFFFFFF


def s32(v):
    v &= MASK
    return v - (1 << 32) if v & 0x8000_0000 else v


def u32(v):
    return v & MASK


class Halt(Exception):
    def __init__(self, code, reason):
        super().__init__(reason)
        self.code = code
        self.reason = reason


class ISS:
    def __init__(self, imem, dmem_words, imem_words=1024, reset_pc=0):
        # Pad to the full array and fill with NOP exactly as imem.v does,
        # so that a wild jump lands on the same instruction in both models.
        self.imem = list(imem) + [0x0000_0013] * (imem_words - len(imem))
        self.iwords = imem_words
        self.dwords = dmem_words
        self.dmem = {}
        self.regs = [0] * 32
        self.pc = reset_pc
        self.minstret = 0
        self.csr = {0x340: 0, 0x305: 0}
        self.out = bytearray()
        self.led = 0
        self.trace = []

    # ---------------- memory ----------------
    def _didx(self, addr):
        return (addr >> 2) & (self.dwords - 1)

    def load_word(self, addr):
        if addr & 0x8000_0000:
            if (addr & 0xFF) == 0x08:
                return self.led
            return 0                       # tx status: never busy in the model
        return self.dmem.get(self._didx(addr), 0)

    def store_word(self, addr, data, strb):
        if addr & 0x8000_0000:
            if (addr & 0xFF) == 0x00 and (strb & 1):
                self.out.append(data & 0xFF)
            elif (addr & 0xFF) == 0x08 and (strb & 1):
                self.led = data & 0xFF
            return
        i = self._didx(addr)
        old = self.dmem.get(i, 0)
        new = 0
        for b in range(4):
            src = data if (strb >> b) & 1 else old
            new |= ((src >> (8 * b)) & 0xFF) << (8 * b)
        self.dmem[i] = new

    # ---------------- one instruction ----------------
    def step(self):
        pc = self.pc
        insn = self.imem[(pc >> 2) & (self.iwords - 1)]

        op = insn & 0x7F
        rd = (insn >> 7) & 0x1F
        f3 = (insn >> 12) & 0x07
        rs1 = (insn >> 15) & 0x1F
        rs2 = (insn >> 20) & 0x1F
        f7 = (insn >> 25) & 0x7F

        a = self.regs[rs1]
        b = self.regs[rs2]

        i_imm = s32(insn) >> 20                  # arithmetic shift sign-extends
        s_imm = (((insn >> 25) & 0x7F) << 5) | ((insn >> 7) & 0x1F)
        s_imm = s_imm - (1 << 12) if s_imm & 0x800 else s_imm
        b_imm = (((insn >> 31) & 1) << 12) | (((insn >> 7) & 1) << 11) | \
                (((insn >> 25) & 0x3F) << 5) | (((insn >> 8) & 0xF) << 1)
        b_imm = b_imm - (1 << 13) if b_imm & 0x1000 else b_imm
        u_imm = insn & 0xFFFF_F000
        j_imm = (((insn >> 31) & 1) << 20) | (((insn >> 12) & 0xFF) << 12) | \
                (((insn >> 20) & 1) << 11) | (((insn >> 21) & 0x3FF) << 1)
        j_imm = j_imm - (1 << 21) if j_imm & 0x100000 else j_imm

        wr = None            # (rd, value)
        mw = None            # (addr, data, strb)
        npc = u32(pc + 4)
        illegal = False

        if op == 0x37:                                        # lui
            wr = (rd, u32(u_imm))
        elif op == 0x17:                                      # auipc
            wr = (rd, u32(pc + u_imm))
        elif op == 0x6F:                                      # jal
            wr = (rd, u32(pc + 4))
            npc = u32(pc + j_imm)
        elif op == 0x67:                                      # jalr
            if f3 != 0:
                illegal = True
            else:
                wr = (rd, u32(pc + 4))
                npc = u32(a + i_imm) & ~1
        elif op == 0x63:                                      # branch
            take = {
                0: lambda: a == b,
                1: lambda: a != b,
                4: lambda: s32(a) < s32(b),
                5: lambda: s32(a) >= s32(b),
                6: lambda: a < b,
                7: lambda: a >= b,
            }.get(f3)
            if take is None:
                illegal = True
            elif take():
                npc = u32(pc + b_imm)
        elif op == 0x03:                                      # loads
            addr = u32(a + i_imm)
            word = self.load_word(addr)
            off = addr & 3
            byte = (word >> (8 * off)) & 0xFF
            half = (word >> (16 if addr & 2 else 0)) & 0xFFFF
            if f3 == 0:
                wr = (rd, u32(byte - 256 if byte & 0x80 else byte))
            elif f3 == 1:
                wr = (rd, u32(half - 65536 if half & 0x8000 else half))
            elif f3 == 2:
                wr = (rd, u32(word))
            elif f3 == 4:
                wr = (rd, byte)
            elif f3 == 5:
                wr = (rd, half)
            else:
                illegal = True
        elif op == 0x23:                                      # stores
            addr = u32(a + s_imm)
            off = addr & 3
            if f3 == 0:
                strb = 1 << off
                data = (b & 0xFF) * 0x0101_0101
            elif f3 == 1:
                strb = 0b1100 if addr & 2 else 0b0011
                data = (b & 0xFFFF) * 0x0001_0001
            elif f3 == 2:
                strb = 0b1111
                data = u32(b)
            else:
                illegal = True
            if not illegal:
                mw = (addr, u32(data), strb)
                self.store_word(addr, u32(data), strb)
        elif op == 0x33 and f7 == 0x01:                       # RV32M
            # Python's // and % floor toward negative infinity; RISC-V
            # truncates toward zero and takes the remainder's sign from
            # the dividend. Both are built from magnitudes here rather
            # than leaning on the language's rounding rule.
            sa, sb = s32(a), s32(b)
            if f3 == 0:                                       # mul
                v = u32(sa * sb)
            elif f3 == 1:                                     # mulh
                v = u32((sa * sb) >> 32)
            elif f3 == 2:                                     # mulhsu
                v = u32((sa * b) >> 32)
            elif f3 == 3:                                     # mulhu
                v = u32((a * b) >> 32)
            elif f3 == 4:                                     # div
                if b == 0:
                    v = 0xFFFF_FFFF
                else:
                    q = abs(sa) // abs(sb)
                    v = u32(-q if (sa < 0) != (sb < 0) else q)
            elif f3 == 5:                                     # divu
                v = 0xFFFF_FFFF if b == 0 else u32(a // b)
            elif f3 == 6:                                     # rem
                if b == 0:
                    v = u32(a)
                else:
                    q = abs(sa) // abs(sb)
                    if (sa < 0) != (sb < 0):
                        q = -q
                    v = u32(sa - q * sb)
            else:                                             # remu
                v = u32(a) if b == 0 else u32(a % b)
            wr = (rd, v)
        elif op in (0x13, 0x33):
            imm = op == 0x13
            rhs = i_imm if imm else b
            sh = (insn >> 20) & 0x1F if imm else (b & 0x1F)
            if imm:
                bad = ((f3 == 1 and f7 != 0x00) or
                       (f3 == 5 and f7 not in (0x00, 0x20)))
            else:
                bad = (f7 not in (0x00, 0x20) or
                       (f7 == 0x20 and f3 not in (0, 5)))
            if bad:
                illegal = True
            else:
                alt = (f7 == 0x20) if not imm else ((insn >> 30) & 1)
                if f3 == 0:
                    v = u32(a - b) if (not imm and alt) else u32(a + rhs)
                elif f3 == 1:
                    v = u32(a << sh)
                elif f3 == 2:
                    v = 1 if s32(a) < s32(rhs) else 0
                elif f3 == 3:
                    v = 1 if a < u32(rhs) else 0
                elif f3 == 4:
                    v = u32(a ^ rhs)
                elif f3 == 5:
                    v = u32(s32(a) >> sh) if alt else u32(a >> sh)
                elif f3 == 6:
                    v = u32(a | rhs)
                else:
                    v = u32(a & rhs)
                wr = (rd, v)
        elif op == 0x0F:                                      # fence
            pass
        elif op == 0x73:                                      # system
            if f3 == 0:
                if (insn >> 20) in (0x000, 0x001):
                    self.commit(pc, insn, None, None)
                    raise Halt(self.regs[10], "ecall" if (insn >> 20) == 0 else "ebreak")
                illegal = True
            elif f3 in (1, 2, 3, 5, 6, 7):
                addr_csr = (insn >> 20) & 0xFFF
                src = rs1 if f3 >= 5 else a
                old = self.csr_read(addr_csr)
                do_wr = True if f3 in (1, 5) else (rs1 != 0)
                if do_wr:
                    if f3 in (1, 5):
                        new = u32(src)
                    elif f3 in (2, 6):
                        new = u32((0 if old is None else old) | src)
                    else:
                        new = u32((0 if old is None else old) & ~src)
                    self.csr_write(addr_csr, new)
                wr = (rd, old)
            else:
                illegal = True
        else:
            illegal = True

        if illegal:
            raise Halt(-1, "illegal instruction %08x at pc %08x" % (insn, pc))

        if wr is not None and wr[0] != 0:
            self.regs[wr[0]] = wr[1] if wr[1] is not None else 0
        self.commit(pc, insn, wr, mw)
        self.pc = npc
        self.minstret += 1

    # ---------------- CSRs ----------------
    # Both hardware performance counters read back as wildcards. mcycle
    # is obviously out of reach for a functional model, but minstret is
    # too: the counter is read in EX while two or three older
    # instructions are still draining through MEM and WB, and how many
    # depends on where the pipeline stalled. Programs that want to check
    # the counters are marked `COSIM: no` and run against the RTL only.
    WILDCARD_CSRS = (0xB00, 0xB80, 0xB02, 0xB82)

    def csr_read(self, addr):
        if addr in self.WILDCARD_CSRS:
            return None
        if addr == 0xF14:
            return 0
        return self.csr.get(addr, 0)

    def csr_write(self, addr, val):
        if addr in (0x340, 0x305):
            self.csr[addr] = val
        # counters and unimplemented addresses ignore writes in the model

    # ---------------- trace ----------------
    def commit(self, pc, insn, wr, mw):
        if wr is not None and wr[0] != 0:
            rd = wr[0]
            val = "xxxxxxxx" if wr[1] is None else "%08x" % u32(wr[1])
        else:
            rd, val = 0, "00000000"
        if mw is not None:
            m = "1 %08x %08x %x" % (u32(mw[0]), u32(mw[1]), mw[2])
        else:
            m = "0 00000000 00000000 0"
        self.trace.append("%08x %08x %02x %s %s" % (u32(pc), u32(insn), rd, val, m))

    def run(self, limit):
        for _ in range(limit):
            self.step()
        raise Halt(-2, "instruction limit (%d) reached" % limit)


def read_hex(path, fill=0, max_words=None):
    """Read hexadecimal words and readmemh @word-address directives."""
    words = []
    index = 0
    with open(path) as f:
        for line in f:
            for token in line.split("//")[0].split():
                if token.startswith("@"):
                    index = int(token[1:], 16)
                    # Reject sparse addresses outside the selected memory
                    # before filling potentially enormous intermediate gaps.
                    if index < 0 or (max_words is not None and index >= max_words):
                        raise ValueError("sparse word address %s outside memory" % token)
                    continue
                value = int(token, 16)
                if index >= len(words):
                    words.extend([fill] * (index + 1 - len(words)))
                words[index] = value
                index += 1
    return words


def main():
    ap = argparse.ArgumentParser(description="Cascade golden-model ISS")
    ap.add_argument("imem_hex")
    ap.add_argument("--dmem-hex")
    ap.add_argument("--dmem-words", type=int, default=1024)
    ap.add_argument("--imem-words", type=int, default=1024)
    ap.add_argument("--trace", help="write the commit log here")
    ap.add_argument("--limit", type=int, default=200000)
    ap.add_argument("--quiet", action="store_true")
    args = ap.parse_args()

    try:
        imem = read_hex(args.imem_hex, fill=0x00000013, max_words=args.imem_words)
        dmem = (read_hex(args.dmem_hex, max_words=args.dmem_words)
                if args.dmem_hex else [])
    except ValueError as e:
        sys.stderr.write("%s\n" % e)
        return 2
    if not imem:
        sys.stderr.write("empty instruction image\n")
        return 2
    if len(imem) > args.imem_words:
        sys.stderr.write("program is %d words, instruction memory holds %d\n"
                         % (len(imem), args.imem_words))
        return 2

    iss = ISS(imem, args.dmem_words, args.imem_words)
    for i, w in enumerate(dmem):
        iss.dmem[i] = w

    try:
        iss.run(args.limit)
        code, reason = -2, "did not terminate"
    except Halt as h:
        code, reason = h.code, h.reason

    if args.trace:
        with open(args.trace, "w") as f:
            f.write("\n".join(iss.trace))
            f.write("\n")

    if not args.quiet:
        if iss.out:
            sys.stdout.write(iss.out.decode("latin-1"))
        print("ISS: %s after %d instructions, a0=%d"
              % (reason, iss.minstret, s32(iss.regs[10])))
    return 0 if code == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
