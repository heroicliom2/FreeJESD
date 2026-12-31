# FreeJESD: open-source simulation and lint. QuestaSim lives in sim/questa.
CORE := rtl/core/fjrx_pkg.sv $(filter-out %/fjrx_pkg.sv,$(sort $(wildcard rtl/core/*.sv)))
TB   := tb/enc8b10b_pkg.sv tb/adc_model.sv tb/gth_model.sv
B    := build
# Needs the slang frontend, e.g. pip install yowasp-yosys; make synth YOSYS=yowasp-yosys
YOSYS ?= yosys

.PHONY: all test lint synth questa clean
all: lint test

test: $(B)/enc.ok $(B)/link8.ok $(B)/link4.ok

$(B)/enc.ok: tb/enc8b10b_pkg.sv tb/tb_enc8b10b.sv
	@mkdir -p $(B)
	iverilog -g2012 -s tb_enc8b10b -o $(B)/enc.vvp $^
	vvp -n $(B)/enc.vvp && touch $@

$(B)/link%.ok: $(CORE) $(TB) tb/tb_link.sv
	@mkdir -p $(B); rm -f $(B)/link$*.vvp
	iverilog -g2012 -s tb_link -Ptb_link.LANES=$* -o $(B)/link$*.vvp $^ 2>&1 | grep -v 'sorry: constant selects' || true
	vvp -n $(B)/link$*.vvp && touch $@

lint:
	verilator --lint-only -Wall --top-module open_jesd204b_rx sim/verilator.vlt $(CORE)

# Trial synthesis up to (not including) LUT mapping: catches unsynthesisable
# code, says nothing about timing.
synth:
	@mkdir -p $(B)
	$(YOSYS) -q -l $(B)/synth.log -p "read_slang --threads 1 --top open_jesd204b_rx $(CORE); synth_xilinx -family xcup -flatten -run begin:map_luts; check -assert; stat"
	@tail -45 $(B)/synth.log

questa:
	$(MAKE) -C sim/questa

clean:
	rm -rf $(B)
