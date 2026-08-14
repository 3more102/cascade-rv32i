# 01_arith -- integer arithmetic, logic and the upper-immediate forms
#
# Convention used by every directed test: a0 holds the id of the check
# currently in flight. Any failed check branches to `fail`, which ecalls
# with that id still in a0. Reaching the end sets a0 to 0 first.

    .text
_start:

    #---------------- addi ----------------
    li   a0, 1
    addi t1, x0, 100
    li   t0, 100
    bne  t1, t0, fail

    li   a0, 2
    addi t1, x0, -1                 # sign extension of a 12-bit immediate
    li   t0, -1
    bne  t1, t0, fail

    li   a0, 3
    addi t1, x0, 2047               # largest positive immediate
    li   t0, 2047
    bne  t1, t0, fail

    li   a0, 4
    addi t1, x0, -2048              # most negative immediate
    li   t0, -2048
    bne  t1, t0, fail

    li   a0, 5
    li   t1, 0x7FFFFFFF
    addi t1, t1, 1                  # wraps to the most negative value
    li   t0, 0x80000000
    bne  t1, t0, fail

    #---------------- add / sub ----------------
    li   a0, 6
    li   t1, 0x12345678
    li   t2, 0x11111111
    add  t3, t1, t2
    li   t0, 0x23456789
    bne  t3, t0, fail

    li   a0, 7
    sub  t3, t1, t2
    li   t0, 0x01234567
    bne  t3, t0, fail

    li   a0, 8
    li   t1, 0
    li   t2, 1
    sub  t3, t1, t2                 # 0 - 1 wraps
    li   t0, -1
    bne  t3, t0, fail

    #---------------- writes to x0 are discarded ----------------
    li   a0, 9
    addi x0, x0, 55
    bne  x0, x0, fail
    li   t0, 0
    bne  x0, t0, fail

    #---------------- slt / sltu ----------------
    li   a0, 10
    li   t1, -1
    li   t2, 1
    slt  t3, t1, t2                 # signed: -1 < 1
    li   t0, 1
    bne  t3, t0, fail

    li   a0, 11
    sltu t3, t1, t2                 # unsigned: 0xFFFFFFFF > 1
    bne  t3, x0, fail

    li   a0, 12
    slti t3, t1, 0
    li   t0, 1
    bne  t3, t0, fail

    li   a0, 13
    sltiu t3, t1, -1                # equal, so not less-than
    bne  t3, x0, fail

    li   a0, 14
    sltiu t3, x0, 1
    li   t0, 1
    bne  t3, t0, fail

    #---------------- bitwise ----------------
    li   a0, 15
    li   t1, 0xF0F0F0F0
    li   t2, 0x0FF00FF0
    and  t3, t1, t2
    li   t0, 0x00F000F0
    bne  t3, t0, fail

    li   a0, 16
    or   t3, t1, t2
    li   t0, 0xFFF0FFF0
    bne  t3, t0, fail

    li   a0, 17
    xor  t3, t1, t2
    li   t0, 0xFF00FF00
    bne  t3, t0, fail

    li   a0, 18
    andi t3, t1, -1                 # immediate sign-extends to all ones
    bne  t3, t1, fail

    li   a0, 19
    ori  t3, x0, -1
    li   t0, -1
    bne  t3, t0, fail

    li   a0, 20
    xori t3, t1, -1                 # xori with -1 is a bitwise not
    li   t0, 0x0F0F0F0F
    bne  t3, t0, fail

    #---------------- lui / auipc ----------------
    li   a0, 21
    lui  t1, 0xABCDE
    li   t0, 0xABCDE000
    bne  t1, t0, fail

    li   a0, 22
    lui  t1, 0
    bne  t1, x0, fail

    li   a0, 23
here1:
    auipc t1, 0                     # auipc 0 yields this instruction's own pc
    la    t0, here1
    bne   t1, t0, fail

    li   a0, 24
here2:
    auipc t1, 1                     # ...plus the shifted upper immediate
    la    t0, here2
    lui   t2, 1
    add   t0, t0, t2
    bne   t1, t0, fail

    li   a0, 0
    ecall

fail:
    ecall
