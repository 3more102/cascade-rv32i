# =====================================================================
# Cascade RV32IM -- build, regression and synthesis
#
# Everything here runs on Icarus Verilog, Yosys and Python 3. There is
# no RISC-V toolchain dependency: tools/asm.py assembles the test
# programs and tools/iss.py is the reference model they are checked
# against.
# =====================================================================

PY       ?= python3
IVERILOG ?= iverilog
YOSYS    ?= yosys
GTKWAVE  ?= gtkwave

BUILD    ?= build
N        ?= 20          # random programs for `make random`
MUT_N    ?= 4           # random programs per mutant
TEST     ?= 06_hazard   # which test `make wave` opens

RTL      := $(wildcard rtl/*.v)
TB       := $(wildcard tb/*.v)
GATES    := $(BUILD)/cascade_core_gates.v

.PHONY: all help test test-uart random synth gate-test mutate check-model lint wave \
        fpga-prog quartus ci clean

all: test

help:
	@echo "Cascade RV32IM"
	@echo ""
	@echo "  make test              unit testbenches + directed tests + co-simulation"
	@echo "  make random N=50       ...and N constrained-random programs"
	@echo "  make synth             Yosys area report and gate netlist"
	@echo "  make gate-test         run the regression on the synthesised netlist"
	@echo "  make mutate            inject known bugs and check the suite catches them"
	@echo "  make check-model       validate the golden model's RV32M semantics"
	@echo "  make lint              elaborate everything with warnings enabled"
	@echo "  make wave TEST=06_hazard   run one test and open the waveform"
	@echo "  make fpga-prog         assemble the FPGA demo into syn/quartus/"
	@echo "  make quartus           full Quartus compile for the DE10-Standard"
	@echo "  make ci                everything CI runs"
	@echo "  make clean"

# ------------------------------------------------------------ testing
test: test-uart
	@$(PY) tools/runtests.py --build $(BUILD)

test-uart: | $(BUILD)
	@$(IVERILOG) -g2005 -Wall -s tb_uart -o $(BUILD)/tb_uart tb/tb_uart.v rtl/uart_tx.v
	@vvp $(BUILD)/tb_uart

random:
	@$(PY) tools/runtests.py --build $(BUILD) --random $(N)

wave:
	@$(PY) tools/runtests.py --build $(BUILD) --only $(TEST) --vcd
	@$(GTKWAVE) $(BUILD)/$(TEST).vcd &

# --------------------------------------------------------- synthesis
synth: | $(BUILD)
	@$(YOSYS) -q -s syn/yosys/synth.ys
	@echo ""
	@awk '/=== design hierarchy ===/,0' $(BUILD)/yosys_area.txt
	@echo "gate netlist: $(GATES)"

$(GATES): $(RTL) syn/yosys/synth.ys | $(BUILD)
	@$(YOSYS) -q -s syn/yosys/synth.ys

gate-test: $(GATES)
	@$(PY) tools/runtests.py --build $(BUILD)/gate --gate $(GATES) --random 5

# ------------------------------------------------------- verification
mutate:
	@$(PY) tools/mutate.py --random $(MUT_N)

# Co-simulation only proves the RTL and the model agree. This is what
# stops them agreeing on the same wrong answer for mul/div.
check-model:
	@$(PY) tools/check_m_semantics.py

lint: | $(BUILD)
	@$(IVERILOG) -g2005 -Wall -DCASCADE_TRACE -I rtl -o $(BUILD)/lint.out \
		-s cascade_soc $(RTL)
	@$(IVERILOG) -g2005 -Wall -I rtl -o $(BUILD)/lint_fpga.out \
		-s cascade_fpga_top $(RTL)
	@$(YOSYS) -q -p "read_verilog -I rtl $(filter-out rtl/cascade_fpga_top.v,$(RTL)); \
		hierarchy -check -top cascade_soc; proc; check -assert"
	@echo "lint: clean"

# ------------------------------------------------------------- FPGA
fpga-prog:
	@$(PY) tools/asm.py syn/fpga_demo.s -o syn/quartus/fpga_demo \
		--imem-words 512 --dmem-words 256
	@echo "wrote syn/quartus/fpga_demo.{imem,dmem}.hex"

quartus: fpga-prog
	cd syn/quartus && quartus_sh --flow compile cascade_de10

# --------------------------------------------------------------- CI
ci: lint check-model test synth gate-test mutate
	@$(PY) tools/runtests.py --build $(BUILD) --random 25 --no-unit

$(BUILD):
	@mkdir -p $(BUILD)

clean:
	@rm -rf $(BUILD)
	@rm -rf syn/quartus/db syn/quartus/incremental_db syn/quartus/output_files
	@rm -f syn/quartus/*.qws syn/quartus/*.rpt syn/quartus/*.summary
	@echo "cleaned"
