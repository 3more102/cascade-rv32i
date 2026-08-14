# 04_jump -- jal, jalr, link registers and nested calls
#
# Besides the plain cases this checks the two details that are easy to
# miss: the link value is the address of the *next* instruction, and
# jalr clears bit 0 of the computed target.

    .text
_start:
    li   sp, 1024                   # stack lives near the top of data RAM

    #---------------- jal links to pc+4 ----------------
    li   a0, 1
here:
    jal  t1, after                  # t1 <- address of the next instruction
    j    fail                       # skipped
after:
    la   t0, here
    addi t0, t0, 4
    bne  t1, t0, fail

    #---------------- jal with x0 discards the link ----------------
    li   a0, 2
    jal  x0, skip1
    j    fail
skip1:

    #---------------- a plain call and return ----------------
    li   a0, 3
    li   t1, 21
    jal  ra, double
    li   t0, 42
    bne  t1, t0, fail

    #---------------- jalr with a nonzero offset ----------------
    li   a0, 4
    la   t2, jtable
    jalr x0, t2, 4                  # second entry of the table
    j    fail
jtable:
    j    fail
    j    jr_ok
jr_ok:

    #---------------- jalr masks bit 0 of the target ----------------
    li   a0, 5
    la   t2, odd_target
    addi t2, t2, 1                  # deliberately misaligned
    jalr x0, t2, 0
    j    fail
odd_target:

    #---------------- nested calls, ra saved on the stack ----------------
    li   a0, 6
    li   t1, 5
    jal  ra, outer
    li   t0, 24                     # ((5*2)+2)*2 == 24
    bne  t1, t0, fail

    #---------------- a return that immediately follows its call --------
    # The very first instruction at the target consumes the ra that the
    # jal is still writing back, so the return leans on the bypass.
    li   a0, 7
    li   t1, 99
    jal  ra, tail_ret
    li   t0, 99
    bne  t1, t0, fail

    li   a0, 0
    ecall

# t1 <- t1 * 2
double:
    add  t1, t1, t1
    ret

# t1 <- ((t1 * 2) + 2) * 2
outer:
    addi sp, sp, -4
    sw   ra, 0(sp)
    jal  ra, double
    addi t1, t1, 2
    jal  ra, double
    lw   ra, 0(sp)
    addi sp, sp, 4
    ret

tail_ret:
    jalr x0, ra, 0                  # reads the ra written by the jal above

fail:
    ecall
