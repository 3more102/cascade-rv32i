# fpga_demo.s -- the program the FPGA build boots
#
# Prints a banner over the UART, then runs a Knight-Rider sweep on the
# LEDs forever. It never executes ECALL, because on hardware there is
# nothing to return to: halting would just freeze the board.
#
# This program lives outside tests/ on purpose -- it does not terminate,
# so the regression cannot run it. The same MMIO paths it uses are
# covered by tests/asm/10_hello.s, which does terminate.

    .equ IO_BASE,   0x80000000
    .equ IO_TX,     0x00
    .equ IO_STATUS, 0x04
    .equ IO_LED,    0x08

# Roughly a tenth of a second at 50 MHz. Each loop iteration is four
# instructions and the pipeline retires about one per cycle, so the
# count is the target cycle budget divided by four.
    .equ DELAY,     1250000

    .text
_start:
    li   s2, IO_BASE
    la   s0, banner
    jal  ra, puts

    li   s3, 1                      # LED pattern
    li   s4, 0                      # 0 = walking left, 1 = walking right

sweep:
    sw   s3, IO_LED(s2)
    jal  ra, delay

    bne  s4, x0, go_right
    slli s3, s3, 1
    li   t0, 0x80
    bne  s3, t0, sweep
    li   s4, 1
    j    sweep

go_right:
    srli s3, s3, 1
    li   t0, 1
    bne  s3, t0, sweep
    li   s4, 0
    j    sweep

#---------------------------------------------------------------------
# puts -- write the NUL-terminated string at s0 to the transmitter
#---------------------------------------------------------------------
puts:
    lbu  t1, 0(s0)
    beq  t1, x0, puts_done
puts_wait:
    lw   t2, IO_STATUS(s2)
    andi t2, t2, 1
    bne  t2, x0, puts_wait
    sb   t1, IO_TX(s2)
    addi s0, s0, 1
    j    puts
puts_done:
    ret

#---------------------------------------------------------------------
# delay -- burn DELAY iterations
#---------------------------------------------------------------------
delay:
    li   t3, DELAY
delay_loop:
    addi t3, t3, -1
    bne  t3, x0, delay_loop
    ret

    .data
banner:
    .string "\nCascade RV32IM -- 5-stage pipeline, running on real silicon.\n"
