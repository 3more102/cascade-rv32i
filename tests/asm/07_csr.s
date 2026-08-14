# 07_csr -- the Zicsr instructions against the read/write CSRs
#
# Only mscratch, mtvec and mhartid appear here. The two performance
# counters move on their own and are checked separately in 11_perf.s,
# which runs against the RTL alone.

    .text
_start:

    #---------------- csrrw returns the old value --------------------
    li   a0, 1
    li   t1, 0x12345678
    csrrw x0, mscratch, t1
    csrr  t2, mscratch
    bne   t2, t1, fail

    li   a0, 2
    li   t3, 0x87654321
    csrrw t4, mscratch, t3          # t4 gets the previous contents
    bne   t4, t1, fail

    li   a0, 3
    csrr  t2, mscratch
    bne   t2, t3, fail

    #---------------- csrrs sets bits --------------------------------
    li   a0, 4
    li   t1, 0x00FF0000
    csrrw x0, mscratch, t1
    li   t2, 0x0000FF00
    csrrs t4, mscratch, t2
    bne   t4, t1, fail              # still returns the value before the set

    li   a0, 5
    csrr  t2, mscratch
    li    s1, 0x00FFFF00
    bne   t2, s1, fail

    #---------------- csrrc clears bits ------------------------------
    li   a0, 6
    li   t2, 0x00FF0000
    csrrc x0, mscratch, t2
    csrr  t2, mscratch
    li    s1, 0x0000FF00
    bne   t2, s1, fail

    #---------------- a zero source field must not write -------------
    li   a0, 7
    li   t1, 0xCAFE0000
    csrrw x0, mscratch, t1
    csrrs t4, mscratch, x0          # reads without writing
    bne   t4, t1, fail

    li   a0, 8
    csrr  t2, mscratch
    bne   t2, t1, fail

    li   a0, 9
    csrrc t4, mscratch, x0
    csrr  t2, mscratch
    bne   t2, t1, fail

    #---------------- csrrw with rd == x0 still writes ---------------
    li   a0, 10
    li   t1, 0x0000BEEF
    csrrw x0, mscratch, t1
    csrr  t2, mscratch
    bne   t2, t1, fail

    #---------------- the immediate forms ----------------------------
    li   a0, 11
    csrrwi t4, mscratch, 31         # writes 31, returns 0xBEEF
    bne    t4, t1, fail

    li   a0, 12
    csrr  t2, mscratch
    li    s1, 31
    bne   t2, s1, fail

    li   a0, 13
    csrrsi x0, mscratch, 0          # zero immediate: read only
    csrr  t2, mscratch
    bne   t2, s1, fail

    li   a0, 14
    li    t1, 0
    csrrw x0, mscratch, t1
    csrrsi x0, mscratch, 5
    csrr  t2, mscratch
    li    s1, 5
    bne   t2, s1, fail

    li   a0, 15
    csrrci x0, mscratch, 4
    csrr  t2, mscratch
    li    s1, 1
    bne   t2, s1, fail

    #---------------- a second read/write CSR ------------------------
    li   a0, 16
    li   t1, 0x00001000
    csrrw x0, mtvec, t1
    csrr  t2, mtvec
    bne   t2, t1, fail

    li   a0, 17
    csrr  t2, mscratch              # writing mtvec left mscratch alone
    li    s1, 1
    bne   t2, s1, fail

    #---------------- mhartid is a read-only zero --------------------
    li   a0, 18
    csrr  t2, mhartid
    bne   t2, x0, fail

    li   a0, 19
    li    t1, -1
    csrrw t4, mhartid, t1           # the write is discarded
    csrr  t2, mhartid
    bne   t2, x0, fail

    #---------------- a CSR result consumed immediately --------------
    li   a0, 20
    li    t1, 0x000F0F0F
    csrrw x0, mscratch, t1
    csrr  t2, mscratch
    addi  t3, t2, 1                 # reads the CSR result off the bypass
    li    s1, 0x000F0F10
    bne   t3, s1, fail

    #---------------- a CSR write whose source is one back -----------
    li   a0, 21
    addi  t1, x0, 0x55
    csrrw x0, mscratch, t1
    csrr  t2, mscratch
    li    s1, 0x55
    bne   t2, s1, fail

    li   a0, 0
    ecall

fail:
    ecall
