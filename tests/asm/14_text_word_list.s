# A text .word list emits one instruction per operand and advances following labels.
.text
_start:
    addi a0, zero, 1
    .word 0x00700393, 0x00338393, 0x00138393
following:
    auipc t0, 0
    addi t1, zero, 16
    bne t0, t1, fail
    la t3, following
    bne t3, t1, fail
    addi t1, zero, 11
    bne t2, t1, fail
    addi a0, zero, 0
fail:
    ecall
