# 11_perf -- the hardware performance counters
#
# COSIM: no
#
# mcycle and minstret are read against the RTL only. A functional model
# has no cycle count at all, and even minstret cannot be predicted: the
# counter is sampled in EX while older instructions are still draining
# through MEM and WB, and how many are in flight depends on where the
# pipeline last stalled. So the model reports both as wildcards and this
# program is excluded from commit-log co-simulation.

    .text
_start:

    #---------------- mcycle advances ----------------
    li   a0, 1
    csrr t1, mcycle
    csrr t2, mcycle
    bgeu t1, t2, fail               # strictly increasing

    li   a0, 2
    csrr t1, mcycle
    nop
    nop
    nop
    nop
    csrr t2, mcycle
    sub  t3, t2, t1
    li   t0, 5                      # five instructions apart, one cycle each
    bne  t3, t0, fail

    #---------------- minstret advances ----------------
    li   a0, 3
    csrr t1, minstret
    csrr t2, minstret
    bgeu t1, t2, fail

    li   a0, 4
    csrr t1, minstret
    nop
    nop
    nop
    csrr t2, minstret
    sub  t3, t2, t1
    li   t0, 4                      # four instructions retired in between
    bne  t3, t0, fail

    #---------------- the upper halves are still zero ----------------
    li   a0, 5
    csrr t1, mcycleh
    bne  t1, x0, fail

    li   a0, 6
    csrr t1, minstreth
    bne  t1, x0, fail

    #---------------- a stall shows up as a cycle but not a retire ----
    # The load-use interlock inserts one bubble, so mcycle gains one
    # more than minstret across this block.
    li   a0, 7
    la   s0, scratch
    li   t4, 7
    sw   t4, 0(s0)
    csrr t1, mcycle
    csrr t2, minstret
    lw   t5, 0(s0)
    add  t6, t5, x0                 # load-use: costs an extra cycle
    csrr t3, mcycle
    csrr t4, minstret
    sub  t1, t3, t1                 # cycles elapsed
    sub  t2, t4, t2                 # instructions retired
    sub  t3, t1, t2
    li   t0, 1
    bne  t3, t0, fail

    #---------------- a store consuming a load result must NOT stall ----
    # rs2 of a store is not needed until MEM, so the load-use interlock
    # deliberately ignores it. That is a timing property, not a value
    # property, so this cycle count is the only thing standing between
    # the exemption and a silent one-cycle regression.
    li   a0, 8
    csrr t1, mcycle
    lw   t5, 0(s0)
    sw   t5, 4(s0)
    csrr t2, mcycle
    sub  t3, t2, t1
    li   t0, 3                      # three instructions, zero bubbles
    bne  t3, t0, fail

    #---------------- ...but a store whose address is loaded does ------
    li   a0, 9
    csrr t1, mcycle
    lw   t5, 8(s0)
    sw   x0, 0(t5)
    csrr t2, mcycle
    sub  t3, t2, t1
    li   t0, 4                      # three instructions plus one bubble
    bne  t3, t0, fail

    #---------------- a taken branch costs two cycles -------------------
    li   a0, 10
    csrr t1, mcycle
    beq  x0, x0, taken
    nop
taken:
    csrr t2, mcycle
    sub  t3, t2, t1
    li   t0, 4                      # two instructions plus two flushed
    bne  t3, t0, fail

    #---------------- a multiply holds EX for three cycles --------------
    # Multi-cycle EX latency has no value signature at all: a divider
    # that took forty cycles would still return the right quotient, and
    # every co-simulation check in the repository would stay green. The
    # three counts below are the only thing pinning it, for the same
    # reason check 8 exists.
    li   a0, 11
    li   t5, 12345
    li   t6, 6789
    csrr t1, mcycle
    mul  t4, t5, t6
    csrr t2, mcycle
    sub  t3, t2, t1
    li   t0, 4                      # two instructions plus two stall cycles
    bne  t3, t0, fail

    #---------------- a divide holds it for thirty-four -----------------
    # Constant latency, so this is an equality and not a bound.
    li   a0, 12
    csrr t1, mcycle
    div  t4, t5, t6
    csrr t2, mcycle
    sub  t3, t2, t1
    li   t0, 35                     # two instructions plus 33 stall cycles
    bne  t3, t0, fail

    #---------------- consuming the result costs nothing extra ----------
    # The multi-cycle stall has already held the consumer in ID until the
    # product reaches EX/MEM, so the ordinary bypass covers it and no
    # load-use-style bubble is added on top of the stall.
    li   a0, 13
    csrr t1, mcycle
    mul  t4, t5, t6
    add  t4, t4, x0
    csrr t2, mcycle
    sub  t3, t2, t1
    li   t0, 5                      # three instructions plus two stall cycles
    bne  t3, t0, fail

    li   a0, 0
    ecall

fail:
    ecall

    .data
scratch:
    .space 16
