# The assembler must decode one escape at a time.
.text
_start:
    addi a0, zero, 1
    la t0, literal
    lbu t1, 0(t0)
    addi t2, zero, 92
    bne t1, t2, fail
    lbu t1, 1(t0)
    addi t2, zero, 110
    bne t1, t2, fail
    lbu t1, 2(t0)
    addi t2, zero, 92
    bne t1, t2, fail
    lbu t1, 3(t0)
    addi t2, zero, 116
    bne t1, t2, fail
    lbu t1, 4(t0)
    addi t2, zero, 92
    bne t1, t2, fail
    lbu t1, 5(t0)
    addi t2, zero, 48
    bne t1, t2, fail
    lbu t1, 6(t0)
    addi t2, zero, 10
    bne t1, t2, fail
    lbu t1, 7(t0)
    addi t2, zero, 9
    bne t1, t2, fail
    lbu t1, 8(t0)
    bne t1, zero, fail
    lbu t1, 9(t0)
    addi t2, zero, 34
    bne t1, t2, fail
    lbu t1, 10(t0)
    bne t1, zero, fail
    la t1, following
    addi t2, zero, 11
    bne t1, t2, fail
    addi a0, zero, 0
fail:
    ecall
.data
literal:
    .string "\\n\\t\\0\n\t\0\""
following:
    .byte 0xA5
