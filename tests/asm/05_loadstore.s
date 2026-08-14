# 05_loadstore -- every load and store width at every byte offset
#
# Loads are checked for correct lane selection and for the difference
# between the signed and unsigned forms. Stores are checked by reading
# the containing word back, which also proves the byte enables leave the
# neighbouring bytes alone.

    .text
_start:
    la   s0, buf

    #---------------- lw ----------------
    li   a0, 1
    lw   t1, 0(s0)
    li   t0, 0x03020100
    bne  t1, t0, fail

    li   a0, 2
    lw   t1, 4(s0)
    li   t0, 0x87654321
    bne  t1, t0, fail

    #---------------- lb at each offset, sign extended ----------------
    li   a0, 3
    lb   t1, 0(s0)
    bne  t1, x0, fail               # 0x00

    li   a0, 4
    lb   t1, 1(s0)
    li   t0, 1
    bne  t1, t0, fail

    li   a0, 5
    lb   t1, 2(s0)
    li   t0, 2
    bne  t1, t0, fail

    li   a0, 6
    lb   t1, 3(s0)
    li   t0, 3
    bne  t1, t0, fail

    li   a0, 7
    lb   t1, 7(s0)                  # 0x87 is negative
    li   t0, -121
    bne  t1, t0, fail

    li   a0, 8
    lbu  t1, 7(s0)
    li   t0, 0x87
    bne  t1, t0, fail

    li   a0, 9
    lb   t1, 4(s0)                  # 0x21 is positive
    li   t0, 0x21
    bne  t1, t0, fail

    #---------------- lh / lhu ----------------
    li   a0, 10
    lh   t1, 0(s0)
    li   t0, 0x0100
    bne  t1, t0, fail

    li   a0, 11
    lh   t1, 2(s0)
    li   t0, 0x0302
    bne  t1, t0, fail

    li   a0, 12
    lh   t1, 6(s0)                  # 0x8765 is negative
    li   t0, 0xFFFF8765
    bne  t1, t0, fail

    li   a0, 13
    lhu  t1, 6(s0)
    li   t0, 0x8765
    bne  t1, t0, fail

    #---------------- sw ----------------
    li   a0, 14
    li   t1, 0xCAFEBABE
    sw   t1, 16(s0)
    lw   t2, 16(s0)
    bne  t2, t1, fail

    #---------------- sb writes exactly one byte ----------------
    li   a0, 15
    li   t1, 0
    sw   t1, 20(s0)                 # clear the word first
    li   t1, 0xAA
    sb   t1, 20(s0)
    lw   t2, 20(s0)
    li   t0, 0x000000AA
    bne  t2, t0, fail

    li   a0, 16
    li   t1, 0xBB
    sb   t1, 21(s0)
    lw   t2, 20(s0)
    li   t0, 0x0000BBAA
    bne  t2, t0, fail

    li   a0, 17
    li   t1, 0xCC
    sb   t1, 22(s0)
    li   t1, 0xDD
    sb   t1, 23(s0)
    lw   t2, 20(s0)
    li   t0, 0xDDCCBBAA
    bne  t2, t0, fail

    #---------------- sh writes exactly two bytes ----------------
    li   a0, 18
    li   t1, 0
    sw   t1, 24(s0)
    li   t1, 0x1234
    sh   t1, 24(s0)
    lw   t2, 24(s0)
    li   t0, 0x00001234
    bne  t2, t0, fail

    li   a0, 19
    li   t1, 0x5678
    sh   t1, 26(s0)
    lw   t2, 24(s0)
    li   t0, 0x56781234
    bne  t2, t0, fail

    li   a0, 20
    li   t1, 0xFFFF9ABC             # only the low half is stored
    sh   t1, 24(s0)
    lw   t2, 24(s0)
    li   t0, 0x56789ABC
    bne  t2, t0, fail

    #---------------- store then load the same address ----------------
    # The load is two instructions behind the store, so it must observe
    # the write that is still in the memory stage when it issues.
    li   a0, 21
    li   t1, 0x0BADF00D
    sw   t1, 28(s0)
    lw   t2, 28(s0)
    bne  t2, t1, fail

    #---------------- a byte written under a word, then read back ------
    li   a0, 22
    li   t1, 0xFFFFFFFF
    sw   t1, 32(s0)
    li   t1, 0
    sb   t1, 33(s0)
    lw   t2, 32(s0)
    li   t0, 0xFFFF00FF
    bne  t2, t0, fail

    li   a0, 23
    lbu  t2, 33(s0)
    bne  t2, x0, fail

    li   a0, 0
    ecall

fail:
    ecall

    .data
buf:
    .word 0x03020100
    .word 0x87654321
    .word 0x00000000
    .word 0x00000000
    .space 32
