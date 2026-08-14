# Cascade — a 5-stage pipelined RV32IM core

[![ci](https://github.com/3more102/cascade-rv32i/actions/workflows/ci.yml/badge.svg)](https://github.com/3more102/cascade-rv32i/actions/workflows/ci.yml)

A complete RV32IM(+Zicsr) processor in Verilog-2001: full operand
bypassing, a load-use interlock, a multi-cycle multiply/divide unit,
branch flushing, a memory-mapped I/O port, and an FPGA build that boots
on a real board.

The interesting part is not the core — it is that **every claim in this
README is checked by something in the repository**, including the claim
that the tests work:

- every retired instruction is compared against an independent golden
  model, on directed *and* constrained-random programs
- the whole regression reruns on the **synthesised gate netlist**, not
  just the source
- 24 deliberate bugs are injected into the RTL to prove the suite
  catches them, and the golden model's own RV32M arithmetic is checked
  against an independent derivation, not just against the RTL

No RISC-V toolchain required. The assembler and the reference model are
in this repo, so `make test` runs on a machine with nothing but Python,
Icarus Verilog and Yosys.

---

## Pipeline

```
        IF              ID              EX             MEM            WB
   +-----------+   +-----------+   +-----------+   +----------+   +---------+
   |    PC     |   |  decode   |   |    ALU    |   |  load /  |   | commit  |
   |  fetch    |-->| regfile   |-->|  branch   |-->|  store   |-->| to regs |
   |           |   |  read     |   |   CSR     |   |  align   |   |         |
   +-----------+   +-----------+   +-----------+   +----------+   +---------+
                         ^               |  ^           |             |
                         |               |  +-----------+             |
                         |               |     EX/MEM -> EX           |
                         |               +----------------------------+
                         |                     MEM/WB -> EX
                         +--------------------------------------------+
                               write-first register file (WB -> ID)
```

- **Bypassing**: EX/MEM and MEM/WB into EX, plus a write-first register
  file that closes WB→ID inside `regfile.v`.
- **Two stall sources, with different shapes.** The load-use interlock
  freezes PC and IF/ID and bubbles ID/EX — the *consumer* has to be
  re-presented. A multi-cycle `MUL`/`DIV` freezes ID/EX as well and
  bubbles EX/MEM instead — the *producer* has to stay put. Getting these
  the same way round is the easiest way to break this core.
- **Store-data exemption**: a store's *data* operand is not consumed
  until MEM, so it never forces a stall; it is caught by a dedicated
  MEM/WB→MEM bypass instead.
- **Control flow**: static not-taken, resolved in EX, fixed 2-cycle
  penalty on a taken transfer.

Full details in [docs/architecture.md](docs/architecture.md).

---

## Results

### Correctness

| check | result |
|-------|--------|
| directed tests | 13/13 pass |
| unit testbenches (ALU, register file) | 2/2 pass |
| constrained-random programs, commit-log co-simulated | 25/25 identical to the model |
| gate-level regression on the synthesised netlist | 18/18 pass, cycle-identical |
| mutation check | 23 killed / 1 equivalent / **0 surviving** |

### Performance

Measured over the whole regression — 15,163 instructions in 32,550
cycles:

| workload | CPI |
|----------|-----|
| straight-line arithmetic (`01_arith`) | 1.03 |
| load/store heavy (`05_loadstore`) | 1.05 |
| hazard torture (`06_hazard`) | 1.13 |
| branch heavy (`03_branch`) | 1.32 |
| bubble sort (`09_sort`) | 1.47 |
| **RV32I directed subset, aggregate** | **1.31** |
| RV32M arithmetic (`12_muldiv`) | 3.60 |
| mul/div against every hazard (`13_muldiv_hazard`) | 4.88 |
| **whole regression, including M-heavy random programs** | **2.15** |

The jump from 1.31 to 2.15 is the divider, and it is worth being precise
about rather than averaging away. Across the random programs, divides
are **2.6 % of the retired instructions and 36 % of the cycles** — a
single `DIV` occupies EX for 34 cycles, so a workload only has to be a
couple of percent divide before the divider dominates the mean. Nothing
about the pipeline got slower; the instruction mix got more expensive.
That is also the honest argument for a radix-4 divider being the first
optimisation worth doing here, ahead of a branch predictor.

The cost model behind those numbers — 2 cycles per taken branch, 1 per
load-use, 2 per multiply, 33 per divide, 0 for everything else — is
asserted directly from software in `tests/asm/11_perf.s` using `mcycle`
and `minstret`.

### Area

Yosys, `abc -g gates`, technology-independent two-input primitives, with
the verification trace port compiled out:

| block | cells | flip-flops |
|-------|-------|-----------|
| multiply / divide unit | 8,538 | 270 |
| register file | 5,278 | 992 |
| pipeline registers and datapath glue | 2,597 | 393 |
| ALU | 1,646 | — |
| CSR file | 1,465 | 192 |
| branch unit | 180 | — |
| decoder + immediate + hazard + forwarding | 331 | — |
| **cascade_core total** | **20,026** | **1,847** |

The M extension is not free: `mul_div.v` is 43 % of the core's gate
count on its own, essentially all of it the 33×33 array multiplier that
`abc -g gates` builds out of two-input primitives. On an FPGA this
number is misleading in the core's favour — the same `*` maps onto DSP
blocks — but the generic figure is the honest one to quote, and it is
the price of turning a 32-cycle software multiply into three cycles.

The register file is the other heavyweight, and about a thousand of its
flip-flops exist because it is reset to zero. That is a deliberate
trade: it gives the hardware the same known starting state as the golden
model, which is what makes commit-log co-simulation work from the first
instruction.

### FPGA — Terasic DE10-Standard (Cyclone V 5CSXFC6D6F31C6)

> **These figures are from the RV32I build, before the M extension was
> added, and have not yet been re-measured.** They are left here because
> they are real measurements of a real compile rather than estimates —
> but `mul_div.v` adds a 33×33 multiplier, so expect the ALM count to
> rise, a handful of DSP blocks to appear where the table says zero, and
> Fmax to fall. Do not quote the 78 MHz figure for the RV32IM core.

Full Quartus Prime 18.1 Lite compile, 512-word instruction and 256-word
data memory:

| metric | value |
|--------|-------|
| ALMs | 5,701 / 41,910 (14 %) |
| registers | 9,650 |
| block RAM / DSP / PLL | 0 |
| **Fmax** | **78.39 MHz** (slow 1100 mV, 85 °C) |
| setup slack at 50 MHz | +7.244 ns, TNS 0 |
| hold slack | +0.324 ns, TNS 0 |

The register count is far above the core's own 1,575 because the data
memory is asynchronous-read with byte enables, which Quartus cannot map
to a block RAM — 256 × 32 bits become 8,192 flip-flops. That is the
price of the combinational-read decision, paid in full and visible here
rather than hidden. Block RAM would need a registered read and a sixth
pipeline stage.

Board build in `syn/quartus/`, top level `cascade_fpga_top.v`: reset
synchroniser, 8N1 UART behind the character port, and an LED register.
The demo program (`syn/fpga_demo.s`) prints a banner over the UART and
runs an LED sweep.

> Pin caveat: `clk`, `rst_n` and `led[2:0]` are taken from a project
> already verified on this board. `led[7:3]` and the UART pin come from
> the DE10-Standard manual and have not been checked against hardware
> here — confirm them before programming.

---

## Quick start

```bash
sudo apt-get install -y iverilog yosys python3     # that is the whole toolchain
make test
```

```
  test               result   retired    cycles     CPI  cosim
  ------------------------------------------------------------------
  tb_alu             PASS           -         -       -  -
  tb_regfile         PASS           -         -       -  -
  01_arith           PASS         160       164   1.025  match
  02_shift           PASS         108       112   1.037  match
  ...
  12_muldiv          PASS         239       861   3.603  match
  13_muldiv_hazard   PASS         287      1401   4.882  match
  ------------------------------------------------------------------
  aggregate: 2960 instructions in 5483 cycles, CPI 1.852
  15/15 passed
```

| command | what it does |
|---------|--------------|
| `make test` | unit testbenches, directed tests, commit-log co-simulation |
| `make random N=200` | 200 constrained-random programs against the golden model |
| `make synth` | Yosys area report and a gate netlist |
| `make gate-test` | rerun the whole regression on that netlist |
| `make mutate` | inject 24 known bugs and confirm the suite catches them |
| `make check-model` | validate the golden model's RV32M semantics independently |
| `make lint` | elaborate under Icarus *and* Yosys with warnings on |
| `make wave TEST=06_hazard` | run one test and open it in GTKWave |
| `make quartus` | full Quartus compile for the DE10-Standard |

---

## How it is verified

Three layers, each catching what the one below cannot. The short
version:

**1. Directed tests.** Thirteen self-checking assembly programs. Each
leaves a verdict in `a0` and executes `ECALL`; a non-zero value is the
id of the check that failed, so a failure names itself.

**2. Commit-log co-simulation.** The core exposes an RVFI-style
retirement trace. `tools/iss.py` is an independent functional model of
the same ISA. Both emit one line per retired instruction —

```
<pc> <insn> <rd> <rd_wdata> <mem_we> <mem_addr> <mem_wdata> <wstrb>
```

— and `tools/cmptrace.py` diffs them, so a divergence is reported at the
instruction that caused it rather than as a wrong answer thousands of
cycles later. `tools/randgen.py` generates programs against that
checker, biased so that dependent instructions land at every distance
the bypass network cares about.

That only proves the two *agree*, which is a weaker statement than it
looks — and RV32M is where the difference bites, because `DIV` truncates
toward zero and `REM` takes the dividend's sign, neither of which is
what Python's `//` and `%` do. So `make check-model` validates `iss.py`
against a second, independent derivation of the same rules over 25,352
operand pairs. Without that step, the RTL and the model could have
agreed on the same wrong sign indefinitely.

**3. Mutation testing.** A green suite proves nothing until it has been
shown to go red. `tools/mutate.py` injects one real defect at a time —
interlock removed, bypass priority inverted, `sra` degraded to `srl`,
`jalr` forgetting to clear bit 0 — and reruns everything.

That last layer paid for itself twice:

- One mutant **survived at first**: removing the store-data stall
  exemption. It cannot be caught by comparing values, because every
  result stays correct — only the cycle count changes. A performance
  property needed a performance assertion, so `11_perf.s` now measures
  it directly with `mcycle`.
- One mutant **survives permanently and correctly**. Removing the
  `!exmem_is_load` guard in the forwarding unit cannot change any
  result, for reasons argued in
  [docs/verification.md](docs/verification.md). It is recorded as a
  proven-equivalent mutant rather than quietly counted as a pass — and
  the guard stays in the RTL regardless.

For the record, the only genuine RTL defect found during development was
caught by **Yosys, not simulation**: the ID/EX bubble was folded into
the asynchronous-reset branch, which simulates perfectly and would have
inferred `flush` and `stall` as asynchronous resets on every ID/EX
register. That is why `make lint` runs a synthesiser.

Full write-up: [docs/verification.md](docs/verification.md).

---

## Layout

```
rtl/                  the core
  cascade_core.v        datapath and pipeline registers
  decoder.v             control decode, one flat combinational block
  forward_unit.v        EX-stage bypass network
  hazard_unit.v         load-use and multi-cycle interlocks, branch flush
  mul_div.v             RV32M multiply/divide, multi-cycle in EX
  alu.v  regfile.v  imm_gen.v  branch_unit.v  csr_file.v
  imem.v  dmem.v  cascade_soc.v      memories and memory-mapped I/O
  uart_tx.v  cascade_fpga_top.v      board wrapper

tb/
  tb_cascade.v          self-checking top testbench + RVFI trace dump
  tb_alu.v  tb_regfile.v

tools/                  no RISC-V toolchain needed
  asm.py                RV32IM + Zicsr assembler, labels and pseudo-ops
  iss.py                golden-model ISS, emits the reference commit log
  randgen.py            constrained-random program generator
  cmptrace.py           commit-log diff
  mutate.py             mutation testing
  check_m_semantics.py  independent check of the model's RV32M rules
  runtests.py           the regression driver

tests/asm/              13 directed self-checking programs
syn/                    Yosys script, Quartus project, FPGA demo program
docs/                   architecture and verification write-ups
```

---

## What is not implemented

Stated plainly, because a portfolio core that claims too much is worse
than one that claims the right amount:

- no traps, exceptions or interrupts — `mtvec` is a register, not a
  vector, and `ECALL`/`EBREAK` stop the machine
- misaligned accesses are not trapped: the low address bits select the
  lane, and a misaligned `lw` returns the containing word (the golden
  model implements the same rule, so the two agree — but it is a
  simplification, not the specification)
- no compressed instructions, no atomics, no floating point
- no caches, no privilege levels beyond machine mode
- static not-taken branches only — no predictor, no BTB
- both memories are asynchronous-read, which is why the FPGA images are
  small; a block-RAM port would need a registered read and a sixth stage

The obvious next steps are a branch target buffer, ID-stage `jal`
resolution to halve the call penalty, and a real trap unit.

---

## License

MIT — see [LICENSE](LICENSE).
