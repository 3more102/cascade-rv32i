# 02_shift -- logical and arithmetic shifts, register and immediate
#
# The interesting cases are the ones a careless implementation gets
# wrong: shifting by zero, shifting by 31, the shift amount being masked
# to five bits, and srl vs sra on a negative value.

    .text
_start:

    #---------------- slli / srli / srai ----------------
    li   a0, 1
    li   t1, 1
    slli t2, t1, 31
    li   t0, 0x80000000
    bne  t2, t0, fail

    li   a0, 2
    slli t2, t1, 0                  # shift by zero is the identity
    bne  t2, t1, fail

    li   a0, 3
    li   t1, 0x80000000
    srli t2, t1, 31
    li   t0, 1
    bne  t2, t0, fail

    li   a0, 4
    srai t2, t1, 31                 # arithmetic: sign fills the whole word
    li   t0, -1
    bne  t2, t0, fail

    li   a0, 5
    srai t2, t1, 0
    bne  t2, t1, fail

    li   a0, 6
    li   t1, -16
    srai t2, t1, 4
    li   t0, -1
    bne  t2, t0, fail

    li   a0, 7
    li   t1, -16
    srli t2, t1, 4                  # logical: zeros shift in
    li   t0, 0x0FFFFFFF
    bne  t2, t0, fail

    #---------------- sll / srl / sra ----------------
    li   a0, 8
    li   t1, 0x12345678
    li   t2, 4
    sll  t3, t1, t2
    li   t0, 0x23456780
    bne  t3, t0, fail

    li   a0, 9
    srl  t3, t1, t2
    li   t0, 0x01234567
    bne  t3, t0, fail

    li   a0, 10
    li   t1, 0x87654321
    sra  t3, t1, t2
    li   t0, 0xF8765432
    bne  t3, t0, fail

    #---------------- only rs2[4:0] counts ----------------
    li   a0, 11
    li   t1, 1
    li   t2, 33                     # 33 & 31 == 1
    sll  t3, t1, t2
    li   t0, 2
    bne  t3, t0, fail

    li   a0, 12
    li   t2, 0xFFFFFFE0             # low five bits are zero: no shift
    sll  t3, t1, t2
    bne  t3, t1, fail

    li   a0, 13
    li   t1, 0x80000000
    li   t2, 0xFFFFFFFF             # 31
    sra  t3, t1, t2
    li   t0, -1
    bne  t3, t0, fail

    #---------------- a shift chain, back to back ----------------
    li   a0, 14
    li   t1, 0xDEADBEEF
    slli t2, t1, 8
    srli t2, t2, 8
    li   t0, 0x00ADBEEF
    bne  t2, t0, fail

    li   a0, 0
    ecall

fail:
    ecall
