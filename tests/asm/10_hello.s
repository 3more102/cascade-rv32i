# 10_hello -- the memory-mapped character port
#
# Walks a NUL-terminated string and pushes each byte at the transmit
# register, polling the status register first exactly as the FPGA build
# has to. In simulation the transmitter is never busy, so the poll falls
# straight through; on hardware it is what keeps the UART from dropping
# characters.

    .equ IO_BASE,   0x80000000
    .equ IO_TX,     0x00
    .equ IO_STATUS, 0x04

    .text
_start:
    la   s0, msg
    li   s1, IO_BASE

putloop:
    lbu  t1, 0(s0)
    beq  t1, x0, done
wait_tx:
    lw   t2, IO_STATUS(s1)
    andi t2, t2, 1
    bne  t2, x0, wait_tx
    sb   t1, IO_TX(s1)
    addi s0, s0, 1
    j    putloop

done:
    #---------------- the string was walked to its terminator --------
    li   a0, 1
    la   t0, msg
    sub  t1, s0, t0
    li   t2, 43                     # length of the message below
    bne  t1, t2, fail

    li   a0, 0
    ecall

fail:
    ecall

    .data
msg:
    .string "Hello from Cascade, a 5-stage RV32IM core.\n"
