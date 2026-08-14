# Cascade — microarchitecture

A 5-stage, in-order, single-issue RV32IM core with the Zicsr counters.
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

### The multi-cycle EX interlock — a different stall shape

`MUL` takes 3 cycles in EX and `DIV` takes 34. That is a stall too, but
it is **not** the load-use stall with a different trigger, and the
distinction is the single easiest thing to get wrong here:

| | load-use | multi-cycle EX |
|---|---|---|
| who is waiting | the **consumer**, in ID | the **producer**, in EX |
| PC, IF/ID | freeze | freeze |
| ID/EX | **bubble** | **freeze** |
| EX/MEM | flows | **bubble** |

A load-use stall has to empty the EX slot so the consumer can be
re-presented next cycle. A multi-cycle stall has to do the opposite: the
producer must stay in EX until it is finished, so ID/EX holds its value
and the empty slot appears *downstream* instead.

```
   mul x5, x1, x2    IF  ID  EX  EX  EX  MEM WB
   add x6, x5, x0        IF  ID  ID  ID  EX  MEM WB   <- ID/EX held
                                     ^^ EX/MEM bubbles here, not ID/EX
```

The two cannot fire at once — one needs a load in EX, the other a
mul/div — so the priority between them is defensive rather than
load-bearing.

This has a consequence that is easy to miss. Because `stall_ex` bubbles
EX/MEM, the bypass network feeding the unit's operands is torn down
underneath it while it runs. A producer that was being forwarded into
`a`/`b` walks off the end of that network: EX/MEM on the request cycle,
MEM/WB on the next, retired on the one after. Meanwhile ID/EX is frozen,
so the `rs1_val`/`rs2_val` latched there are the values read from the
register file *before* that producer wrote back — stale, and they stay
stale, because a frozen ID/EX never re-reads.

```
   add x1, x2, x3    IF  ID  EX  MEM WB
   xor x6, x7, x8        IF  ID  EX  MEM WB
   mul x5, x1, x4            IF  ID  EX  EX  EX
                                       ^   ^   ^
                                       |   |   ID/EX rs1_val, stale
                                       |   MEM/WB holds xor, no hit
                                       MEM/WB holds add, bypass correct
```

So from the second stall cycle onward there is, in general, no correct
source for the operands anywhere in the pipeline. `mul_div.v` therefore
latches both on its request cycle — the one cycle where forwarding is
guaranteed right — and never reads them again. `req` is level-held
rather than a pulse, and only the idle state acts on it, which makes the
capture self-limiting.

This is not a comment anyone should take on trust, so it is settled
empirically: `tools/mutate.py` carries a mutant that re-reads `a`/`b`
combinationally instead of using the latched copies, and the directed
distance-2 case in `13_muldiv_hazard.s` kills it.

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

## 4. The multiply/divide unit

`mul_div.v` sits beside the ALU in EX and drives the `stall_ex` shape
described above. It is a small FSM: idle → capture → compute → done.

**Multiply.** All four variants come out of one 33×33 signed product.
Each operand is widened to 33 bits with a sign bit chosen per operation:

| | rs1 | rs2 |
|---|---|---|
| `MUL` | either (low half only) | either |
| `MULH` | signed | signed |
| `MULHSU` | signed | **unsigned** |
| `MULHU` | unsigned | unsigned |

`MUL` takes the low 32 bits of the product and the other three take the
high 32. Widening to 33 bits is what makes a single signed multiplier
cover the unsigned cases, and `MULHSU` — the one that cannot be built
from the other two — falls out for free. The product is registered
rather than fed straight into the EX result mux, so the multiplier's
carry chain does not have to share a cycle with the mux and the EX/MEM
setup time.

**Divide.** A plain radix-2 restoring divider over operand *magnitudes*,
one quotient bit per cycle, 32 iterations, with the signs reapplied at
the end: the quotient takes the XOR of the operand signs, the remainder
always takes the dividend's. Working in magnitudes is what keeps the
loop itself unsigned and identical for `DIV` and `DIVU`.

The two results the spec calls out by name need less special-casing than
they look like they should:

- **Divide by zero** must give an all-ones quotient and a remainder
  equal to the dividend. The quotient needs an explicit override. The
  *remainder does not*: with a zero divisor the loop never subtracts, so
  it shifts the dividend straight through and the sign fixup restores it
  exactly. Adding an override there would be a second way of computing
  the same value — which is why there isn't one.
- **Signed overflow**, `DIV(-2³¹, -1)`, must return `-2³¹`. This needs
  no special case at all. `|-2³¹|` is `0x80000000`, the quotient
  magnitude comes out `0x80000000`, and both operands are negative so no
  negation is applied. The required answer falls out of the magnitude
  arithmetic, and `REM` of the same pair gives 0 as it must.

Both claims are load-bearing rather than decorative, so both are pinned
by directed tests in `13_muldiv_hazard.s` and by mutants in
`tools/mutate.py`.

---

## 5. Cycle cost model

Everything the pipeline can cost you:

| event | cost | why |
|-------|------|-----|
| any instruction | 1 cycle | single-issue, in order |
| `MUL` family | +2 | 3 cycles in EX |
| `DIV` family | +33 | 34 cycles in EX, constant |
| taken branch or jump | +2 | shadow flush, resolved in EX |
| load feeding the next instruction's EX operand | +1 | result not ready until end of MEM |
| load feeding the next instruction's *store data* | +0 | MEM/WB→MEM bypass |
| everything else | +0 | fully bypassed |

Every value in that table is asserted directly by `tests/asm/11_perf.s`,
from software, using `mcycle` and `minstret`. That is not decoration:
multi-cycle EX latency has no value signature whatsoever. A divider that
took forty cycles instead of thirty-four would return the right quotient
every time and leave the entire co-simulation suite green. The same is
true of the store-data exemption. Both are pinned by cycle counts
because nothing else can see them.

Measured CPI is **1.31** over the RV32I directed subset and **2.15**
over the whole regression. The gap is entirely the divider: across the
random programs, divides are 2.6 % of the retired instructions and
36 % of the cycles.

---

## 6. Memory and I/O

Harvard: separate instruction and data address spaces. Both memories
read combinationally, so a fetch completes inside IF and a load
completes inside MEM without an extra stage.

That decision has a measurable price. On the DE10-Standard build the
instruction memory becomes a LUT ROM, but the data memory — async read
*and* byte-enabled writes — cannot map to a block RAM at all, so its
256 × 32 bits become 8,192 flip-flops. On the RV32I build the core
itself held 1,575 flip-flops while the board build reported 9,650 —
almost the entire difference is that one memory. (Those two numbers are
from the pre-M-extension compile and have not been re-measured; the
generic Yosys count for the RV32IM core is 1,847. The conclusion is
unaffected, because the memory dominates either way.) A block-RAM port would need a registered read and either a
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

## 7. CSRs

`mcycle`/`mcycleh`, `minstret`/`minstreth`, `mscratch`, `mtvec`,
`mhartid`. `mcycle` counts every cycle out of reset; `minstret` counts
WB-stage retirements, so the difference between them is exactly the
pipeline's stall and flush cost — which is how `11_perf.s` measures the
cost model above from software.

CSR accesses happen in EX. There is no trap or exception machinery:
`mtvec` is a plain read/write register, and `ECALL`/`EBREAK` stop the
machine rather than vectoring.

---

## 8. Reset

Asynchronous assert, synchronous release, with a three-stage
synchroniser in `cascade_fpga_top.v`. The architectural register file is
reset to zero. That costs about a thousand flip-flops that a production
core would not spend, and it is a deliberate trade: it gives the
hardware the same known starting state the golden model has, which is
what makes commit-log co-simulation possible from the first instruction
instead of after a warm-up.

---

## 9. What is not implemented

- No traps, exceptions or interrupts (`mtvec` is a register, not a vector)
- No misaligned-access fault
- No compressed instructions, no atomics, no floating point
- The divider is radix-2: 34 cycles, constant regardless of operands. A
  radix-4 divider would halve that; an early-exit one would beat it on
  small operands at the cost of a variable latency the cost model would
  then have to describe
- No caches, no memory protection, no privilege levels beyond machine mode
- Static not-taken only: no branch predictor, no BTB
- `FENCE` retires as a NOP — correct for a single hart with no caches
