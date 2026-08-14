# 12_muldiv -- the eight RV32M operations over the sign quadrants
#
# Every operation is checked with both operands positive, both negative,
# and one of each, because that is where the three interesting pieces of
# the divider live: the magnitude conversion on the way in, the quotient
# sign (xor of the operand signs) and the remainder sign (dividend only).
#
# The multiplies are checked at the 32-bit boundary as well, since MULH,
# MULHSU and MULHU differ only in how the operands are extended to 33
# bits -- operands small enough to fit comfortably would not tell them
# apart.
#
# a0 carries the case number; it is zeroed just before the final ecall.

    .text
_start:

    #---------------- MUL: low half, signedness irrelevant -------------
    li   a0, 1
    li   t1, 7
    li   t2, 6
    mul  t3, t1, t2
    li   s1, 42
    bne  t3, s1, fail

    li   a0, 2
    li   t1, -7
    li   t2, 6
    mul  t3, t1, t2
    li   s1, -42
    bne  t3, s1, fail

    li   a0, 3
    li   t1, -7
    li   t2, -6
    mul  t3, t1, t2
    li   s1, 42
    bne  t3, s1, fail

    # low half wraps and must not saturate or sign-extend
    li   a0, 4
    li   t1, 0x00010000
    li   t2, 0x00010000
    mul  t3, t1, t2                 # 2^32 -> low half is zero
    bne  t3, x0, fail

    #---------------- MULH: signed x signed ----------------------------
    li   a0, 5
    li   t1, 0x40000000             # 2^30
    li   t2, 4
    mulh t3, t1, t2                 # 2^32 -> upper half is 1
    li   s1, 1
    bne  t3, s1, fail

    li   a0, 6
    li   t1, -1
    li   t2, -1
    mulh t3, t1, t2                 # (+1) -> upper half 0
    bne  t3, x0, fail

    li   a0, 7
    li   t1, -1
    li   t2, 1
    mulh t3, t1, t2                 # (-1) -> upper half all ones
    li   s1, -1
    bne  t3, s1, fail

    #---------------- MULHU: unsigned x unsigned -----------------------
    li   a0, 8
    li   t1, -1                     # 0xFFFFFFFF as unsigned
    li   t2, -1
    mulhu t3, t1, t2                # (2^32-1)^2 >> 32 = 0xFFFFFFFE
    li   s1, 0xFFFFFFFE
    bne  t3, s1, fail

    li   a0, 9
    li   t1, 0x80000000
    li   t2, 2
    mulhu t3, t1, t2                # 2^32 -> 1
    li   s1, 1
    bne  t3, s1, fail

    #---------------- MULHSU: signed x unsigned ------------------------
    # This is the one that cannot be built from the other two. rs1 is
    # sign-extended, rs2 is not.
    li   a0, 10
    li   t1, -1                     # signed -1
    li   t2, -1                     # unsigned 0xFFFFFFFF
    mulhsu t3, t1, t2               # -(2^32-1) >> 32 = -1
    li   s1, -1
    bne  t3, s1, fail

    li   a0, 11
    li   t1, 0x80000000             # signed -2^31
    li   t2, 2
    mulhsu t3, t1, t2               # -2^32 -> upper half -1
    li   s1, -1
    bne  t3, s1, fail

    # same operands as case 9, but rs1 signed this time -- the two must
    # disagree, which is what proves the signedness is really wired
    li   a0, 12
    li   t1, 0x80000000
    li   t2, 2
    mulhsu t3, t1, t2
    li   s1, 1
    beq  t3, s1, fail               # must NOT match the MULHU answer

    #---------------- DIV / REM: all four sign quadrants ---------------
    li   a0, 13
    li   t1, 20
    li   t2, 3
    div  t3, t1, t2
    li   s1, 6
    bne  t3, s1, fail
    rem  t4, t1, t2
    li   s1, 2
    bne  t4, s1, fail

    li   a0, 14
    li   t1, -20
    li   t2, 3
    div  t3, t1, t2                 # truncates toward zero, not -inf
    li   s1, -6
    bne  t3, s1, fail
    rem  t4, t1, t2                 # sign follows the dividend
    li   s1, -2
    bne  t4, s1, fail

    li   a0, 15
    li   t1, 20
    li   t2, -3
    div  t3, t1, t2
    li   s1, -6
    bne  t3, s1, fail
    rem  t4, t1, t2
    li   s1, 2
    bne  t4, s1, fail

    li   a0, 16
    li   t1, -20
    li   t2, -3
    div  t3, t1, t2
    li   s1, 6
    bne  t3, s1, fail
    rem  t4, t1, t2
    li   s1, -2
    bne  t4, s1, fail

    #---------------- DIVU / REMU treat the same bits as unsigned ------
    li   a0, 17
    li   t1, -20                    # 0xFFFFFFEC unsigned
    li   t2, 3
    divu t3, t1, t2
    li   s1, 1431655758             # 0xFFFFFFEC / 3 = 4294967276 / 3
    bne  t3, s1, fail
    remu t4, t1, t2
    li   s1, 2
    bne  t4, s1, fail

    li   a0, 18
    li   t1, 0x80000000
    li   t2, 2
    divu t3, t1, t2
    li   s1, 0x40000000
    bne  t3, s1, fail
    div  t4, t1, t2                 # same bits, signed: -2^31 / 2
    li   s1, 0xC0000000
    bne  t4, s1, fail

    #---------------- exact division leaves no remainder ---------------
    li   a0, 19
    li   t1, 1000000
    li   t2, 1000
    div  t3, t1, t2
    li   s1, 1000
    bne  t3, s1, fail
    rem  t4, t1, t2
    bne  t4, x0, fail

    #---------------- divisor larger than dividend ---------------------
    li   a0, 20
    li   t1, 5
    li   t2, 100
    div  t3, t1, t2
    bne  t3, x0, fail
    rem  t4, t1, t2
    li   s1, 5
    bne  t4, s1, fail

    #---------------- divide by one and by itself ----------------------
    li   a0, 21
    li   t1, -12345
    li   t2, 1
    div  t3, t1, t2
    bne  t3, t1, fail
    div  t4, t1, t1
    li   s1, 1
    bne  t4, s1, fail

    li   a0, 0
    ecall

fail:
    ecall
