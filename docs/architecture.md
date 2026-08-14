# Cascade — microarchitecture

A 5-stage, in-order, single-issue RV32I core with the Zicsr counters.
Everything here is deliberately classical: the point of the design is
that each mechanism is visible and testable, not that it is clever.

---

## 1. Pipeline

```
        IF              ID              EX             MEM            WB
   +-----------+   +-----------+   +-----------+   +----------+   +---------+
   |    PC     |   |  decode   |   |    ALU    |   |  load /  |   | commit  |
   |  fetch    |-->| regfile   |-->|  branch   |-->|  store   |-->| to regs |
   |           |   |  read     |   |   CSR     |   |  align   |   |         |
   +-----------+   +-----------+   +-----------+   +----------+   +---------+
        |               |               |               |              |
      IF/ID           ID/EX           EX/MEM         MEM/WB
```

| stage | what happens |
|-------|--------------|
| IF  | PC drives the instruction memory; the fetched word lands in IF/ID |
| ID  | full control decode, immediate generation, register file read |
| EX  | operand bypass, ALU, branch/jump resolution, CSR read-modify-write |
| MEM | store alignment and byte enables, load extraction and sign extension |
| WB  | architectural register write, retirement |

The register file is written in WB and read in ID. It reads *write-first*:
a read in the same cycle as a write returns the new value, which closes
the WB→ID path inside `regfile.v` and keeps it out of the datapath.

---

## 2. Data hazards

Two bypass paths feed the EX-stage operand muxes:

```
                     +---------------------------+
                     |                           v
   ID/EX --> [ mux ] --> ALU --> EX/MEM --> [ mux ] --> MEM/WB --> regfile
               ^  ^                                        |
               |  +----------------------------------------+
               |            MEM/WB -> EX  (two ahead)
               +-------------------------------------------
                            EX/MEM -> EX  (one ahead)
```

`forward_unit.v` picks EX/MEM first because it is the more recent
producer. A write to `x0` is never a bypass source, since the ISA
discards it.

That covers every producer/consumer distance except one. A **load**
does not have its result until the end of MEM, one cycle too late for a
consumer in EX. `hazard_unit.v` detects that case, freezes the PC and
IF/ID for a cycle, and pushes a bubble into ID/EX:

```
   lw  x5, 0(x1)     IF  ID  EX  MEM WB
   add x6, x5, x0        IF  ID  ..  EX  MEM WB      <- one bubble
```

### The store-data exemption

A store's `rs2` is its *data*, and data is not consumed until MEM — one
full stage later than an address operand. So this pair needs no stall:

```
   lw x5, 0(x1)      IF  ID  EX  MEM WB
   sw x5, 0(x2)          IF  ID  EX  MEM            <- no bubble
                                      ^ value arrives from MEM/WB here
```

The decoder marks this with `rs2_at_ex`, which is set for R-type and
branches but cleared for stores. A dedicated MEM/WB→MEM bypass in
`cascade_core.v` supplies the value. Only the *address* operand of a
store can force a stall.

This is worth about 1% of total cycles on the random programs and is the
one case in the design where correctness and timing are decoupled — the
results stay right if you remove it, only the cycle count changes. It is
therefore checked by a cycle count, in `tests/asm/11_perf.s`, not by a
value comparison.

---

## 3. Control hazards

Branches and jumps resolve in EX under a static not-taken policy. A
taken transfer kills the two instructions behind it — the ones in ID and
IF — by clearing IF/ID and ID/EX:

```
   beq x1, x2, L     IF  ID  EX
   (shadow)              IF  ID  x                  <- killed
   (shadow)                  IF  x                  <- killed
   L: ...                        IF  ID  EX
```

The instruction *in* EX is never killed, which is why EX-stage side
effects (CSR writes) are safe without any speculation tracking.

Fixed cost: **2 cycles per taken control transfer**, 0 for not-taken.

---

## 4. Cycle cost model

Everything the pipeline can cost you:

| event | cost | why |
|-------|------|-----|
| any instruction | 1 cycle | single-issue, in order |
| taken branch or jump | +2 | shadow flush, resolved in EX |
| load feeding the next instruction's EX operand | +1 | result not ready until end of MEM |
| load feeding the next instruction's *store data* | +0 | MEM/WB→MEM bypass |
| everything else | +0 | fully bypassed |

Measured CPI across the regression is **1.28**, and every value in the
table above is asserted directly by `tests/asm/11_perf.s`.

---

## 5. Memory and I/O

Harvard: separate instruction and data address spaces. Both memories
read combinationally, so a fetch completes inside IF and a load
completes inside MEM without an extra stage.

That decision has a measurable price. On the DE10-Standard build the
instruction memory becomes a LUT ROM, but the data memory — async read
*and* byte-enabled writes — cannot map to a block RAM at all, so its
256 × 32 bits become 8,192 flip-flops. The core itself holds 1,575; the
board build reports 9,650. Almost the entire difference is that one
memory. A block-RAM port would need a registered read and either a
sixth stage or a fetch stall, which is the natural next change if the
design ever needs a larger memory.

Data address bit 31 selects I/O:

| address | access | function |
|---------|--------|----------|
| `0x0000_0000` … | R/W | data RAM (aliases above its size) |
| `0x8000_0000` | W | character out |
| `0x8000_0004` | R | status, bit 0 = transmitter busy |
| `0x8000_0008` | R/W | 8-bit LED register |

Misaligned accesses are **not** trapped: the address's low bits select
the byte or half-word lane and a misaligned `lw` returns the containing
word. The golden model implements the same rule, so the two agree, but
it is a simplification rather than the specified behaviour.

---

## 6. CSRs

`mcycle`/`mcycleh`, `minstret`/`minstreth`, `mscratch`, `mtvec`,
`mhartid`. `mcycle` counts every cycle out of reset; `minstret` counts
WB-stage retirements, so the difference between them is exactly the
pipeline's stall and flush cost — which is how `11_perf.s` measures the
cost model above from software.

CSR accesses happen in EX. There is no trap or exception machinery:
`mtvec` is a plain read/write register, and `ECALL`/`EBREAK` stop the
machine rather than vectoring.

---

## 7. Reset

Asynchronous assert, synchronous release, with a three-stage
synchroniser in `cascade_fpga_top.v`. The architectural register file is
reset to zero. That costs about a thousand flip-flops that a production
core would not spend, and it is a deliberate trade: it gives the
hardware the same known starting state the golden model has, which is
what makes commit-log co-simulation possible from the first instruction
instead of after a warm-up.

---

## 8. What is not implemented

- No traps, exceptions or interrupts (`mtvec` is a register, not a vector)
- No misaligned-access fault
- No M extension (multiply/divide), no compressed instructions
- No caches, no memory protection, no privilege levels beyond machine mode
- Static not-taken only: no branch predictor, no BTB
- `FENCE` retires as a NOP — correct for a single hart with no caches
