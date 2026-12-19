# Cascade — verification

A pipelined core is easy to get *almost* right. The failures that matter
are not "the ALU adds wrong"; they are "the third instruction after a
taken branch reads a stale register once every few thousand cycles". A
test plan built out of hand-written checks will not find those, because
nobody writes the case they did not think of.

So the strategy here has three layers, and each one exists to catch what
the layer below it cannot.

---

## 1. Directed tests — does each mechanism work at all?

Thirteen assembly programs in `tests/asm/`, each self-checking: the
program computes its own verdict, leaves it in `a0`, and executes
`ECALL`. Zero means pass; anything else is the id of the check that
failed, so a failure names itself without a debugger.

| test | covers |
|------|--------|
| `01_arith` | add/sub/logic/compare, immediate boundaries, `lui`, `auipc`, writes to `x0` |
| `02_shift` | all six shifts, shift-by-0 and 31, `rs2[4:0]` masking, `srl` vs `sra` |
| `03_branch` | all six branches taken and not-taken, signed/unsigned boundaries |
| `04_jump` | `jal`/`jalr`, link values, nested calls, target bit-0 masking |
| `05_loadstore` | every width at every byte offset, sign extension, byte enables |
| `06_hazard` | every bypass distance, the load-use stall, the store-data exemption, flush |
| `07_csr` | all six Zicsr forms, zero-source-field write suppression, read-only CSRs |
| `08_fib` | a real program: counted loop, memory traffic, dependent chain |
| `09_sort` | bubble sort — nested loops and a very high taken-branch rate |
| `10_hello` | the memory-mapped character port, including the busy poll |
| `11_perf` | the cycle cost model, via `mcycle` and `minstret` |
| `12_muldiv` | all eight RV32M ops over the four sign quadrants, plus both spec-mandated edge results |
| `13_muldiv_hazard` | the multi-cycle stall against every pipeline mechanism it can collide with |

`06_hazard` is the one that earns its keep. It walks producer/consumer
distances 1 through 4 individually, checks that a write to `x0` is never
forwarded, and — the two cases most likely to be wrong — verifies that a
taken branch's shadow neither writes a register nor reaches memory.

`13_muldiv_hazard` is its counterpart for the M extension, and it exists
because the multi-cycle stall is a *different shape* from the load-use
stall, not the same mechanism with another trigger (see
[architecture.md §2](architecture.md)). Getting the two the same way
round holds ID/EX when it should bubble it, which corrupts the
instruction *behind* the multiply rather than the multiply itself — so
the test deliberately puts a multiply or divide next to each thing that
could notice: forwarding at distance 1 and 2, back-to-back mul/mul and
div/div, `rd` aliasing `rs1`, a load feeding a multiply, a multiply
feeding a store's data and a store's address, a multiply in a branch
shadow and at a branch target, a multiply writing `x0`, a `jalr` target
computed by a divide, and a divide inside a counted loop.

---

## 2. Commit-log co-simulation — is it right on programs nobody wrote?

`tools/iss.py` is an independent functional model of the same ISA. The
RTL exposes an RVFI-style retirement trace, and both sides emit one line
per retired instruction:

```
<pc> <insn> <rd> <rd_wdata> <mem_we> <mem_addr> <mem_wdata> <wstrb>
```

`tools/cmptrace.py` diffs them. This matters more than comparing final
register state: a divergence is reported at the exact instruction that
caused it, with both sides' architectural state, instead of showing up
as a wrong number several thousand instructions later.

`tools/randgen.py` then generates programs against that checker. It
biases operand selection towards very recently written registers, so
dependent instructions land at every distance the bypass network cares
about, and it packs in loads, stores, branches, loops and calls. Its
constraints exist only to keep programs terminating and in bounds:

- branches only jump forward, so no unintended loop can form
- the one backward branch per loop is a decrement-to-zero counter on a
  register no other instruction is allowed to write
- data accesses are word-aligned off a reserved base register
- calls are emitted as matched `jal`/`jalr` pairs
- the cycle counter is never read, because no functional model can
  predict it

Every random program is checked instruction by instruction against the
model. Failures are reproducible from the seed alone.

### The blind spot co-simulation has by construction

Co-simulation proves the RTL and the model *agree*. It does not prove
either is right. For most of RV32I that gap is narrow, because the
directed tests pin the values independently. RV32M is where it stops
being narrow: `DIV` truncates toward zero and `REM` takes the dividend's
sign, which is **not** what Python's `//` and `%` do, and it would be
entirely possible to write the same off-by-a-sign into `iss.py` and
`mul_div.v` and watch them agree all day.

So `iss.py`'s M semantics were checked against a second, independent
derivation — `math.trunc` and `math.fmod` on the mathematical quotient,
a different code path from the model's own magnitude-plus-sign-fixup —
over every ordered pair from a 13-value corner list (0, ±1, ±2, −2³¹,
2³¹−1, ±(2³¹−1), small primes) plus 3,000 random pairs, for all eight
operations:

```
checked 25352, skipped 0, mismatches: 0
```

That is the step that makes the RTL-vs-model comparison mean something
for this extension rather than just meaning the two were written by the
same person on the same afternoon.

### Why the counters are wildcards

`mcycle` is obviously beyond a functional model. `minstret` is too, and
the reason is worth stating: the counter is read in EX while two or
three older instructions are still draining through MEM and WB, and
*how many* depends on where the pipeline last stalled. Both counters are
therefore emitted as `xxxxxxxx` by the model and treated as don't-cares
only in the reference register-data field. The checker still requires a
known eight-digit RTL value there and rejects unknown or malformed fields
rather than treating an undefined hardware value as a match. `11_perf.s`
checks the counters against the RTL alone and is the only test excluded
from co-simulation.

---

## 3. Mutation testing — is the suite actually load-bearing?

A green suite proves nothing until it has been shown to go red.
`tools/mutate.py` injects one deliberate defect at a time into a scratch
copy of the RTL and reruns the regression against it. Each mutant is a
bug a real 5-stage core could plausibly ship with:

| mutation | killed by |
|----------|-----------|
| load-use interlock removed | most of the suite |
| branch flush removed | `03_branch`, `04_jump`, `06_hazard`, `08_fib` |
| multi-cycle EX interlock removed | `11_perf`, `12_muldiv`, `13_muldiv_hazard` |
| store-data operand no longer exempt from the stall | `11_perf` (a cycle count — no value changes) |
| bypass priority inverted | almost everything |
| `x0` treated as a real bypass source | `06_hazard` |
| a load in EX/MEM used as a bypass source | *equivalent — see below* |
| MEM-stage store-data bypass removed | `06_hazard` |
| `lb` loses its sign extension | `05_loadstore` |
| `sh` byte-enables stuck low | `05_loadstore`, random |
| `jalr` forgets to clear bit 0 | `04_jump` |
| `sra` degraded to a logical shift | `02_shift`, random |
| shift amount not masked to five bits | `02_shift`, random |
| `bge`/`blt` swapped | `03_branch`, `09_sort` |
| register file loses write-first bypass | almost everything |
| `csrrs` with a zero source field writes anyway | `10_hello`, `11_perf` |
| multiply operands re-read every cycle instead of latched once | `10_hello`, `13_muldiv_hazard`, random |
| quotient sign never reapplied | `10_hello`, `12_muldiv`, `13_muldiv_hazard` |
| remainder takes the divisor's sign instead of the dividend's | `12_muldiv`, `13_muldiv_hazard`, random |
| divide-by-zero result not forced to all ones | `13_muldiv_hazard`, random |
| `MULHSU` sign-extends its unsigned operand | `12_muldiv`, random |
| multiplier never sign-extends `rs1` | `12_muldiv`, random |
| divider runs one iteration short | `11_perf`, `12_muldiv`, `13_muldiv_hazard` |
| `MULH` returns the low half of the product | `12_muldiv`, random |

Result: **23 killed, 1 equivalent, 0 surviving.**

Three of these were only caught after the fact, and each changed the
test plan:

- **The store-data mutation initially survived.** It cannot be caught by
  any value comparison — removing the exemption keeps every result
  correct and only costs a cycle. It is now killed by a direct cycle
  count in `11_perf.s`. A performance property needed a performance
  assertion.

- **The MEM-stage store-data bypass mutation also initially survived,**
  and for a more embarrassing reason: `06_hazard.s` had a directed case
  for exactly this path — a load feeding a store's data operand at
  distance 1 — but by that point in the file, register `t2` already
  happened to hold the same value the load was about to fetch (check 9
  had loaded the identical address two checks earlier). Deleting the
  bypass makes the store write the *stale* value instead of the fresh
  one, and here the stale value and the fresh value were the same
  32-bit word, so the wrong RTL produced the right answer by accident.
  Mutation testing does not care why a test passes, only that it does,
  which is exactly why this needed a mutant to surface it. The fix
  inverts `t2` immediately before the load (`xori t2, t2, -1`) so a
  missing bypass is structurally guaranteed to write something
  distinguishable. The lesson generalises: any directed check that
  reuses a register or address from an earlier check should be read
  with the question "could the wrong answer coincide with the right
  one here?", because equality is the one failure a diff-based checker
  cannot see past.

- **The load-bypass mutation survives and always will.** Removing the
  `!exmem_is_load` guard in `forward_unit.v` cannot change any result:
  the interlock already keeps every EX-stage consumer away from a load
  in EX/MEM, and the single consumer it lets through on purpose — a
  store's data operand — is corrected by the MEM-stage bypass one cycle
  later. It is recorded in `mutate.py` as a proven-equivalent mutant
  rather than counted as a pass. The guard stays in the RTL anyway,
  because the store-data path should not silently depend on a second
  bypass for its correctness.

---

## 4. Gate-level regression

`make synth` writes a flattened, `abc`-mapped gate netlist. Because
`cascade_soc` binds the core by module name, that netlist drops straight
into the same testbench, and `make gate-test` reruns the whole
regression — directed, random and co-simulation — on the synthesised
result. Cycle counts and commit logs are identical to the RTL.

This is what closes the gap between "the source is correct" and "what
synthesis produced is correct".

---

## 5. Unit testbenches

`tb_alu.v` checks the ALU against an independently written behavioural
model across all 10 operations × 100 corner-value pairs plus 20,000
random vectors. `tb_regfile.v` checks the three properties the datapath
depends on: `x0` reads zero through a write, a normal write is visible
next cycle, and a same-cycle read returns the value being written.

---

## 6. What found the bugs

Honest accounting of what each layer actually caught during development:

- **Yosys** found the only real RTL defect: the ID/EX bubble was folded
  into the asynchronous-reset branch (`if (!rst_n || ex_bubble)`). That
  simulates correctly and would have inferred `flush` and `stall` as
  asynchronous resets on every ID/EX register. Simulation cannot see it;
  a synthesiser refuses to. It is why `make lint` runs Yosys and not
  just Icarus.
- **Mutation testing** found the hole in the test plan (the store-data
  cycle property) and proved one guard redundant.
- **Directed and random tests** found assembler and model bugs — an
  unsigned CSR address encoded through a signed immediate check, a
  double sign-extension in the S-type immediate — which is exactly what
  an independent reference model is for: when the two disagree, either
  one of them can be wrong, and you have to go and find out which.

---

## Running it

```bash
make test              # unit + directed + co-simulation
make random N=200      # 200 random programs
make gate-test         # the same suite on the synthesised netlist
make mutate            # inject the known bugs and confirm they are caught
make check-model       # validate the golden model's RV32M semantics
make wave TEST=06_hazard
```
