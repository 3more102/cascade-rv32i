# 06_hazard -- the pipeline interlocks, one case at a time
#
# This is the test that actually exercises the parts of the design that
# are not in the ISA manual: the two bypass paths, the write-first
# register file, the load-use stall, the store-data exemption, and the
# flush that kills a taken branch's shadow.
#
# Instruction distances in the comments are dynamic distances, so bear
# in mind that `li` assembles to two instructions.

    .text
_start:
    la   s0, hbuf

    #---------------- RAW at every distance ----------------
    li   a0, 1                      # distance 1: EX/MEM bypass
    addi t1, x0, 11
    addi t2, t1, 1
    li   s1, 12
    bne  t2, s1, fail

    li   a0, 2                      # distance 2: MEM/WB bypass
    addi t1, x0, 20
    nop
    addi t2, t1, 1
    li   s1, 21
    bne  t2, s1, fail

    li   a0, 3                      # distance 3: write-first register file
    addi t1, x0, 30
    nop
    nop
    addi t2, t1, 1
    li   s1, 31
    bne  t2, s1, fail

    li   a0, 4                      # distance 4: no bypass involved
    addi t1, x0, 40
    nop
    nop
    nop
    addi t2, t1, 1
    li   s1, 41
    bne  t2, s1, fail

    #---------------- a fully dependent chain ----------------
    li   a0, 5
    addi t1, x0, 1
    add  t2, t1, t1
    add  t3, t2, t2
    add  t4, t3, t3
    add  t5, t4, t4
    add  t6, t5, t5
    li   s1, 32
    bne  t6, s1, fail

    #---------------- both operands bypassed at once ----------------
    li   a0, 6
    addi t1, x0, 3
    addi t2, x0, 4
    add  t3, t1, t2                 # t2 from EX/MEM, t1 from MEM/WB
    li   s1, 7
    bne  t3, s1, fail

    #---------------- a write to x0 must never be forwarded ------------
    li   a0, 7
    addi t1, x0, 5
    add  x0, t1, t1                 # architecturally a no-op
    add  t2, x0, x0
    bne  t2, x0, fail

    #---------------- load-use: consumer one instruction later ---------
    li   a0, 8
    li   t1, 0x11223344
    sw   t1, 0(s0)
    lw   t2, 0(s0)
    add  t3, t2, x0                 # must stall one cycle
    bne  t3, t1, fail

    #---------------- load-use: consumer two instructions later --------
    li   a0, 9
    lw   t2, 0(s0)
    nop
    add  t3, t2, x0                 # bypasses from MEM/WB, no stall
    bne  t3, t1, fail

    #---------------- a load feeding a store's data operand -------------
    # rs2 of a store is not needed until MEM, so this must NOT stall --
    # it is caught by the MEM/WB -> MEM store-data bypass instead. t2 is
    # inverted first: check 9 left it holding this same 0x11223344, and
    # without the poison a missing bypass would write the stale value
    # right back, matching by coincidence instead of by correctness.
    li   a0, 10
    xori t2, t2, -1
    lw   t2, 0(s0)
    sw   t2, 4(s0)
    lw   t3, 4(s0)
    bne  t3, t1, fail

    #---------------- a load feeding a store's address operand ---------
    # rs1 *is* needed in EX, so this one has to stall.
    li   a0, 11
    li   t6, 0x5A5A5A5A
    la   t4, hbuf
    addi t4, t4, 16
    sw   t4, 12(s0)
    lw   t5, 12(s0)
    sw   t6, 0(t5)                  # address comes from the load
    lw   t3, 16(s0)
    bne  t3, t6, fail

    #---------------- store data straight out of the ALU ---------------
    li   a0, 12
    li   t1, 0x0000ABCD
    add  t2, t1, x0
    sw   t2, 28(s0)                 # data produced one instruction back
    lw   t3, 28(s0)
    bne  t3, t1, fail

    #---------------- a branch reading a load result -------------------
    li   a0, 13
    li   t1, 7
    sw   t1, 20(s0)
    lw   t2, 20(s0)
    bne  t2, t1, fail               # comparison stalls on the load

    #---------------- jalr taking its target from a load ---------------
    li   a0, 14
    la   t4, jtgt
    sw   t4, 24(s0)
    lw   t5, 24(s0)
    jalr x0, t5, 0
    j    fail
jtgt:

    #---------------- a taken branch kills its shadow -------------------
    li   a0, 15
    li   t1, 0
    beq  x0, x0, skipme
    li   t1, 1                      # both of these are in the shadow
    addi t1, t1, 100                # and must never take effect
skipme:
    bne  t1, x0, fail

    #---------------- the shadow must not write memory ------------------
    li   a0, 16
    sw   x0, 36(s0)
    li   t3, 0x7777
    beq  x0, x0, skipst
    sw   t3, 36(s0)                 # flushed before it reaches memory
skipst:
    lw   t4, 36(s0)
    bne  t4, x0, fail

    #---------------- back-to-back loads, both results used ------------
    li   a0, 17
    li   t1, 0x0000AAAA
    li   t2, 0x00005555
    sw   t1, 40(s0)
    sw   t2, 44(s0)
    lw   t3, 40(s0)
    lw   t4, 44(s0)
    add  t5, t3, t4
    li   s1, 0x0000FFFF
    bne  t5, s1, fail

    #---------------- a load whose address came from a load ------------
    li   a0, 18
    la   t1, hbuf
    addi t1, t1, 40
    sw   t1, 48(s0)
    lw   t2, 48(s0)
    lw   t3, 0(t2)                  # address from the previous load
    li   s1, 0x0000AAAA
    bne  t3, s1, fail

    li   a0, 0
    ecall

fail:
    ecall

    .data
hbuf:
    .space 64
