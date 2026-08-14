# 09_sort -- bubble sort over a signed array in data memory
#
# Nested loops, a data-dependent swap and a lot of taken branches, so
# the flush path gets a workout. Two independent checks afterwards: the
# array must be ascending, and the sum must be unchanged by sorting.

    .text
_start:
    la   s0, arr
    li   s1, 12                     # element count

    addi t0, s1, -1                 # outer pass counter
outer:
    beq  t0, x0, sorted
    li   t1, 0                      # inner index
    mv   t2, s0                     # cursor
inner:
    bge  t1, t0, next_pass
    lw   t3, 0(t2)
    lw   t4, 4(t2)
    ble  t3, t4, no_swap
    sw   t4, 0(t2)
    sw   t3, 4(t2)
no_swap:
    addi t2, t2, 4
    addi t1, t1, 1
    j    inner
next_pass:
    addi t0, t0, -1
    j    outer

sorted:
    #---------------- every neighbour pair is in order ----------------
    li   a0, 1
    mv   t2, s0
    addi t5, s1, -1
check:
    beq  t5, x0, check_done
    lw   t3, 0(t2)
    lw   t4, 4(t2)
    bgt  t3, t4, fail
    addi t2, t2, 4
    addi t5, t5, -1
    j    check
check_done:

    #---------------- the extremes landed where they should ----------
    li   a0, 2
    lw   t3, 0(s0)
    li   t0, -500
    bne  t3, t0, fail

    li   a0, 3
    lw   t3, 44(s0)
    li   t0, 1000
    bne  t3, t0, fail

    #---------------- sorting preserved the sum ----------------------
    li   a0, 4
    mv   t2, s0
    mv   t5, s1
    li   t6, 0
sum:
    lw   t3, 0(t2)
    add  t6, t6, t3
    addi t2, t2, 4
    addi t5, t5, -1
    bne  t5, x0, sum
    li   t0, 934
    bne  t6, t0, fail

    li   a0, 0
    ecall

fail:
    ecall

    .data
arr:
    .word 42
    .word -7
    .word 1000
    .word 3
    .word -1
    .word 250
    .word 99
    .word 0
    .word -500
    .word 17
    .word 64
    .word -33
