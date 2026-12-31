RTL_CORE = rtl/rv32i_alu.v rtl/rv32i_regfile.v rtl/rv32i_branch_pred.v \
           rtl/rv32i_hazard_unit.v rtl/rv32i_lsu.v rtl/rv32i_core.v

.PHONY: all lint sim synth clean

all: lint sim synth

lint:
	verilator --lint-only -Wall -Irtl --top-module rv32i_core $(RTL_CORE)

sim:
	python3 scripts/rv32_verify.py

synth:
	yosys -q -s synth/synth.ys

clean:
	rm -f *.vvp *.vcd synth/*.log
