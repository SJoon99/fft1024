# 1024-point FFT VHDL simulation (GHDL).
#
# Targets:
#   make            # analyze + elaborate + run testbench
#   make wave       # same as 'make', plus VCD dump for GTKWave
#   make clean      # remove build artifacts
#
# Requires GHDL (any backend) with VHDL-2008 support.

GHDL       ?= ghdl
GHDL_FLAGS := --std=08 --ieee=synopsys --work=work

SRC := fft1024_pkg.vhd fft1024.vhd
TB  := fft1024_tb.vhd

STOP_TIME ?= 2ms

.PHONY: all sim wave clean

all: sim

sim:
	$(GHDL) -a $(GHDL_FLAGS) $(SRC) $(TB)
	$(GHDL) -e $(GHDL_FLAGS) fft1024_tb
	$(GHDL) -r $(GHDL_FLAGS) fft1024_tb --stop-time=$(STOP_TIME)

wave:
	$(GHDL) -a $(GHDL_FLAGS) $(SRC) $(TB)
	$(GHDL) -e $(GHDL_FLAGS) fft1024_tb
	$(GHDL) -r $(GHDL_FLAGS) fft1024_tb --stop-time=$(STOP_TIME) --vcd=fft1024.vcd
	@echo "Open with: gtkwave fft1024.vcd"

clean:
	rm -f *.o *.cf fft1024_tb work-obj*.cf fft1024.vcd
