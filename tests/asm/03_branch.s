# 03_branch -- every conditional branch, taken and not taken
#
# Each condition is checked twice: once where it must be taken and once
# where it must fall through. The signed/unsigned pairs are exercised on
# the boundary values where the two disagree, which is the only place a
# swapped comparator shows up.

    .text
_start:

    #---------------- beq / bne ----------------
    li   a0, 1
    li   t1, 42
    li   t2, 42
    beq  t1, t2, beq_ok
    j    fail
beq_ok:
    li   a0, 2
    li   t2, 43
    beq  t1, t2, fail               # must fall through

    li   a0, 3
    bne  t1, t2, bne_ok
    j    fail
bne_ok:
    li   a0, 4
    li   t2, 42
    bne  t1, t2, fail

    #---------------- blt / bge, signed ----------------
    li   a0, 5
    li   t1, -1
    li   t2, 1
    blt  t1, t2, blt_ok
    j    fail
blt_ok:
    li   a0, 6
    blt  t2, t1, fail

    li   a0, 7
    bge  t2, t1, bge_ok
    j    fail
bge_ok:
    li   a0, 8
    bge  t1, t2, fail

    li   a0, 9
    bge  t1, t1, bge_eq             # bge is >=, so equality is taken
    j    fail
bge_eq:

    li   a0, 10
    li   t1, 0x80000000             # most negative
    li   t2, 0x7FFFFFFF             # most positive
    blt  t1, t2, blt_ext
    j    fail
blt_ext:

    #---------------- bltu / bgeu, unsigned ----------------
    li   a0, 11
    li   t1, 0xFFFFFFFF
    li   t2, 1
    bltu t2, t1, bltu_ok            # 1 < 0xFFFFFFFF unsigned
    j    fail
bltu_ok:
    li   a0, 12
    bltu t1, t2, fail               # ...and not the other way round

    li   a0, 13
    blt  t1, t2, blt_signed_ok      # but signed, 0xFFFFFFFF is -1
    j    fail
blt_signed_ok:

    li   a0, 14
    bgeu t1, t2, bgeu_ok
    j    fail
bgeu_ok:
    li   a0, 15
    bgeu t2, t1, fail

    li   a0, 16
    bgeu t1, t1, bgeu_eq
    j    fail
bgeu_eq:

    #---------------- a backward branch loop ----------------
    li   a0, 17
    li   t1, 10                     # counter
    li   t2, 0                      # accumulator
sum_loop:
    add  t2, t2, t1
    addi t1, t1, -1
    bne  t1, x0, sum_loop
    li   t0, 55                     # 10+9+...+1
    bne  t2, t0, fail

    #---------------- a branch whose operand is one instruction old ----
    # The comparison feeds off the EX bypass with no cycles to spare.
    li   a0, 18
    li   t1, 7
    addi t2, t1, 1
    beq  t1, t2, fail
    li   a0, 19
    addi t2, t1, 0
    bne  t1, t2, fail

    #---------------- not-taken branches in a row ----------------
    li   a0, 20
    li   t1, 5
    beq  t1, x0, fail
    bne  t1, t1, fail
    blt  t1, x0, fail
    bltu x0, x0, fail
    bge  x0, t1, fail
    bgeu x0, t1, fail

    li   a0, 0
    ecall

fail:
    ecall
