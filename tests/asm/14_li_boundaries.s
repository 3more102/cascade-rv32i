# Valid signed/unsigned RV32 spellings reconstruct identical register bits.
.text
_start:
    addi a0, zero, 1
    li t0, -2147483648
    li t1, 0x80000000
    bne t0, t1, fail
    lui t2, 0x80000
    bne t0, t2, fail
    li t0, 0xffffffff
    addi t1, zero, -1
    bne t0, t1, fail
    li t0, 2147483647
    lui t2, 0x80000
    addi t2, t2, -1
    bne t0, t2, fail
    addi a0, zero, 0
fail:
    ecall
