# 13_muldiv_hazard -- RV32M edge cases and the multi-cycle EX interlock
#
# Two groups. The first is the arithmetic the spec calls out by name:
# division by zero and the one signed quotient that overflows. The
# second is the part that is not in the manual at all -- what happens to
# the pipeline while EX is occupied for 3 or 34 cycles.
#
# The forwarding cases matter more than they look. While the unit is
# busy it starves EX/MEM into bubbles, so a producer being forwarded into
# its operands walks off the end of the bypass network mid-operation,
# and the frozen ID/EX behind it still holds the pre-writeback value.
# Every "a mul/div consumes a fresh result" case below is really a check
# that the unit captured its operands on the request cycle -- the one
# cycle where forwarding was guaranteed correct.
#
# Distance 2 is the case that discriminates. At distance 1 the MEM/WB
# bypass happens to still be pointing at the producer one cycle later,
# so a unit that re-read its operands would get away with it; at
# distance 2 it would not.

    .text
_start:
    la   s0, mbuf

    #==================================================================
    # division by zero: quotient all ones, remainder is the dividend
    #==================================================================
    li   a0, 1
    li   t1, 42
    div  t3, t1, x0
    li   s1, -1
    bne  t3, s1, fail
    rem  t4, t1, x0
    bne  t4, t1, fail

    li   a0, 2
    li   t1, 42
    divu t3, t1, x0
    li   s1, 0xFFFFFFFF
    bne  t3, s1, fail
    remu t4, t1, x0
    bne  t4, t1, fail

    # a *negative* dividend over zero -- the case where a naive sign
    # fixup applied to the all-ones quotient would produce +1
    li   a0, 3
    li   t1, -42
    div  t3, t1, x0
    li   s1, -1
    bne  t3, s1, fail
    rem  t4, t1, x0
    li   s1, -42
    bne  t4, s1, fail

    # zero over zero
    li   a0, 4
    div  t3, x0, x0
    li   s1, -1
    bne  t3, s1, fail
    rem  t4, x0, x0
    bne  t4, x0, fail

    #==================================================================
    # signed overflow: -2^31 / -1 has no positive representation
    #==================================================================
    li   a0, 5
    li   t1, 0x80000000
    li   t2, -1
    div  t3, t1, t2                 # spec says the dividend comes back
    bne  t3, t1, fail
    rem  t4, t1, t2                 # and the remainder is zero
    bne  t4, x0, fail

    # the unsigned reading of the same bits is an ordinary division
    li   a0, 6
    li   t1, 0x80000000
    li   t2, -1                     # 0xFFFFFFFF unsigned
    divu t3, t1, t2                 # 2^31 / (2^32-1) = 0
    bne  t3, x0, fail
    remu t4, t1, t2
    bne  t4, t1, fail

    #==================================================================
    # extremes of the magnitude conversion
    #==================================================================
    li   a0, 7
    li   t1, 0x80000000
    li   t2, 1
    div  t3, t1, t2                 # |-2^31| must not overflow to 0
    bne  t3, t1, fail

    li   a0, 8
    li   t1, 0x7FFFFFFF
    li   t2, -1
    div  t3, t1, t2
    li   s1, 0x80000001             # -(2^31-1)
    bne  t3, s1, fail

    li   a0, 9
    li   t1, -1
    li   t2, -1
    div  t3, t1, t2
    li   s1, 1
    bne  t3, s1, fail
    rem  t4, t1, t2
    bne  t4, x0, fail

    #==================================================================
    # forwarding out of the multi-cycle unit
    #==================================================================
    # distance 1: the consumer is in ID while the unit runs, and takes
    # the EX/MEM bypass the cycle after the result appears
    li   a0, 10
    li   t1, 6
    li   t2, 7
    mul  t3, t1, t2
    addi t4, t3, 1
    li   s1, 43
    bne  t4, s1, fail

    # distance 2: MEM/WB bypass
    li   a0, 11
    li   t1, 6
    li   t2, 7
    mul  t3, t1, t2
    nop
    addi t4, t3, 1
    li   s1, 43
    bne  t4, s1, fail

    # a branch reading the result resolves it in EX
    li   a0, 12
    li   t1, 9
    li   t2, 9
    mul  t3, t1, t2
    li   s1, 81
    bne  t3, s1, fail

    #==================================================================
    # back-to-back multi-cycle operations
    #==================================================================
    # The second mul latches its operands on its own first EX cycle,
    # while the first mul is still in MEM. One cycle later EX/MEM has
    # been bubbled and the bypass would read the wrong thing.
    li   a0, 13
    li   t1, 3
    li   t2, 4
    mul  t3, t1, t2                 # 12
    mul  t4, t3, t3                 # 144, both operands forwarded
    li   s1, 144
    bne  t4, s1, fail

    # same shape with the long-latency unit
    li   a0, 14
    li   t1, 1000
    li   t2, 4
    div  t3, t1, t2                 # 250
    div  t4, t3, t2                 # 62
    li   s1, 62
    bne  t4, s1, fail

    # mixed: a divide feeding a multiply
    li   a0, 15
    li   t1, 100
    li   t2, 7
    div  t3, t1, t2                 # 14
    mul  t4, t3, t3                 # 196
    li   s1, 196
    bne  t4, s1, fail

    # rd aliasing rs1
    li   a0, 16
    li   t1, 5
    mul  t1, t1, t1                 # 25
    mul  t1, t1, t1                 # 625
    li   s1, 625
    bne  t1, s1, fail

    #==================================================================
    # interaction with the load-use interlock
    #==================================================================
    # A load feeding a mul stalls first for the load, then again for the
    # multiply. Two different stall shapes back to back.
    li   a0, 17
    li   t1, 11
    sw   t1, 0(s0)
    lw   t2, 0(s0)
    mul  t3, t2, t2                 # operand comes straight off the load
    li   s1, 121
    bne  t3, s1, fail

    # a mul result stored to memory: rs2 is consumed in MEM, a stage
    # later than the unit produced it
    li   a0, 18
    li   t1, 12
    li   t2, 12
    mul  t3, t1, t2
    sw   t3, 4(s0)
    lw   t4, 4(s0)
    li   s1, 144
    bne  t4, s1, fail

    # a mul result used as a store *address*
    li   a0, 19
    li   t1, 2
    li   t2, 4
    mul  t3, t1, t2                 # offset 8
    add  t3, t3, s0
    li   t5, 0x5A5A
    sw   t5, 0(t3)
    lw   t6, 8(s0)
    bne  t6, t5, fail

    #==================================================================
    # control flow around the unit
    #==================================================================
    # a mul in a taken branch's shadow must never reach EX
    li   a0, 20
    li   t3, 0
    li   t1, 100
    li   t2, 100
    beq  x0, x0, skipmul
    mul  t3, t1, t2                 # flushed in ID, never starts
    div  t3, t1, t2                 # likewise
skipmul:
    bne  t3, x0, fail

    # a mul as the first instruction at a branch target
    li   a0, 21
    li   t1, 8
    li   t2, 8
    beq  x0, x0, tgtmul
    j    fail
tgtmul:
    mul  t3, t1, t2
    li   s1, 64
    bne  t3, s1, fail

    # a mul writing x0 changes nothing but still occupies EX
    li   a0, 22
    li   t1, 123
    li   t2, 456
    mul  x0, t1, t2
    div  x0, t1, t2
    bne  x0, x0, fail

    # a jump whose target register is produced by a divide
    li   a0, 23
    la   t1, tgtjalr
    li   t2, 1
    div  t3, t1, t2                 # t3 = address of tgtjalr
    jalr x0, t3, 0
    j    fail
tgtjalr:

    #==================================================================
    # a loop with a divide in the body -- exercises the interlock
    # repeatedly against a taken branch
    #==================================================================
    li   a0, 24
    li   t1, 1024
    li   t2, 2
    li   t5, 0                      # iteration count
loopdiv:
    div  t1, t1, t2
    addi t5, t5, 1
    bne  t1, x0, loopdiv            # 1024 -> 1 -> 0, so 11 iterations
    li   s1, 11
    bne  t5, s1, fail

    li   a0, 0
    ecall

fail:
    ecall

    .data
mbuf:
    .space 64
