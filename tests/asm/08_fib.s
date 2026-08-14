# 08_fib -- a real program rather than a list of checks
#
# Writes the first 16 Fibonacci numbers into memory, reads them back and
# sums them. The sum of the first n Fibonacci numbers is F(n+2)-1, so
# 16 terms must total 2583. This mixes loads, stores, a counted loop and
# a dependent arithmetic chain the way ordinary compiled code does.

    .text
_start:
    la   s0, fibs
    li   s1, 16                     # how many terms

    li   t1, 1                      # F(n-1)
    li   t2, 1                      # F(n)
    mv   t3, s0                     # write pointer
    mv   t4, s1                     # loop counter

gen:
    sw   t1, 0(t3)
    add  t5, t1, t2                 # F(n+1)
    mv   t1, t2
    mv   t2, t5
    addi t3, t3, 4
    addi t4, t4, -1
    bne  t4, x0, gen

    #---------------- sum them back out of memory ----------------
    li   a0, 1
    mv   t3, s0
    mv   t4, s1
    li   t6, 0
sum:
    lw   t5, 0(t3)
    add  t6, t6, t5                 # accumulator depends on the load
    addi t3, t3, 4
    addi t4, t4, -1
    bne  t4, x0, sum

    li   t0, 2583
    bne  t6, t0, fail

    #---------------- spot-check individual terms ----------------
    li   a0, 2
    lw   t1, 0(s0)                  # F(1) == 1
    li   t0, 1
    bne  t1, t0, fail

    li   a0, 3
    lw   t1, 28(s0)                 # eighth term == 21
    li   t0, 21
    bne  t1, t0, fail

    li   a0, 4
    lw   t1, 60(s0)                 # sixteenth term == 987
    li   t0, 987
    bne  t1, t0, fail

    li   a0, 0
    ecall

fail:
    ecall

    .data
fibs:
    .space 64
