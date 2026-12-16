# Simulation makefile for the ECE 385 CNN accelerator.
#
# Targets:
#   make sim         - run the Layer-1 testbench with iverilog
#   make sim_mac     - run the MAC unit testbench with iverilog
#   make regen_mem   - (re)generate all .mem files and SV ref vectors
#   make clean       - remove build artefacts
#
# Requires iverilog >= 11 for full SystemVerilog 2012 support.

IVERILOG ?= iverilog
VVP      ?= vvp
IFLAGS   ?= -g2012 -Wall

RTL  := rtl/mac_unit.sv rtl/line_buffer.sv rtl/conv_layer.sv
TB_L := tb/tb_conv_layer.sv
TB_M := tb/tb_mac_unit.sv

BUILD := build

.PHONY: sim sim_mac regen_mem clean

sim: $(BUILD)/conv_layer.vvp | mem/input_image.mem
	cd . && $(VVP) $(BUILD)/conv_layer.vvp

sim_mac: $(BUILD)/mac_unit.vvp
	cd . && $(VVP) $(BUILD)/mac_unit.vvp

$(BUILD)/conv_layer.vvp: $(RTL) $(TB_L) | $(BUILD)
	$(IVERILOG) $(IFLAGS) -o $@ $(RTL) $(TB_L)

$(BUILD)/mac_unit.vvp: rtl/mac_unit.sv $(TB_M) | $(BUILD)
	$(IVERILOG) $(IFLAGS) -o $@ rtl/mac_unit.sv $(TB_M)

$(BUILD):
	mkdir -p $(BUILD)

mem/input_image.mem:
	@echo ".mem files missing — running python/export_to_hw.py ..."
	cd ../python && python3 export_to_hw.py

regen_mem:
	cd ../python && python3 export_to_hw.py

clean:
	rm -rf $(BUILD)
