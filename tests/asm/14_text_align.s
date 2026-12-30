# Text alignment inserts executable NOP padding and relocates labels.
.text
_start:
    addi a0, zero, 1
    .align 4
aligned:
    auipc t0, 0
    addi t1, zero, 16
    bne t0, t1, fail
    la t2, aligned
    bne t2, t1, fail
    j target
    .align 5
target:
    auipc t0, 0
    addi t1, zero, 64
    bne t0, t1, fail
    addi a0, zero, 0
fail:
    ecall
