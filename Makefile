# CFU Proving Ground since 2025-02    Copyright(c) 2025 Archlab. Science Tokyo
# Released under the MIT license https://opensource.org/licenses/mit

GCC     := /home/dkumagai/riscv/rv32im/bin/riscv32-unknown-elf-gcc
GPP     := /home/dkumagai/riscv/rv32im/bin/riscv32-unknown-elf-g++
OBJCOPY := /home/dkumagai/riscv/rv32im/bin/riscv32-unknown-elf-objcopy
OBJDUMP := /home/dkumagai/riscv/rv32im/bin/riscv32-unknown-elf-objdump
VIVADO  := /home/dkumagai/amd/2026.1/Vivado/bin/vivado
VPP     :=/home/dkumagai/amd/2026.1/Vitis/2024.1/bin/v++
RTLSIM  := /usr/bin/verilator

GOWIN_IDE       ?= /home/dkumagai/gowin/IDE
GOWIN_SH        ?= $(GOWIN_IDE)/bin/gw_sh
GOWIN_PRELOAD   ?= /usr/lib/x86_64-linux-gnu/libfreetype.so.6
GOWIN_LIB_PATH  ?= $(GOWIN_IDE)/lib
GOWIN_PROGRAMMER_DIR ?= /home/dkumagai/gowin/Programmer/bin
GOWIN_PROGRAMMER     ?= $(GOWIN_PROGRAMMER_DIR)/programmer_cli
GOWIN_DEVICE_tangnano20k := GW2AR-18C
GOWIN_DEVICE_tangnano9k  := GW1NR-9C
GOWIN_DEVICE         ?= $(GOWIN_DEVICE_$(TARGET))

# TARGET := arty_a7
# TARGET := cmod_a7
# TARGET := nexys_a7
TARGET := tangnano9k
# TARGET := tangnano20k

USE_HLS ?= 0
PROG_CFLAGS ?= -Os -ffunction-sections -fdata-sections
PROG_LDFLAGS ?= -Wl,--gc-sections

ifneq ($(filter $(TARGET),tangnano20k tangnano9k),)
FPGA_APP := gowin
else
FPGA_APP := vivado
endif

PART_arty_a7  := xc7a35tcsg324-1
PART_nexys_a7 := xc7a100tcsg324-1
PART_cmod_a7  := xc7a35ticpg236-1L

HLS_PART = $(or $(PART_$(TARGET)),$(error HLS is not supported for TARGET=$(TARGET)))
HLS_CFG  := constr/cfu_hls.cfg

.PHONY: build prog initf run bit conf init clean
all: prog build

build:
	$(RTLSIM) --binary --trace --top-module top --Wno-WIDTHTRUNC --Wno-WIDTHEXPAND -o top *.v
	gcc -O2 dispemu/dispemu.c -o build/dispemu -lcairo -lX11

# Strip comments before reading a Verilog definition, without expanding macros.
define read_memory_size
$(or $(shell config=$$(cpp -fpreprocessed -P -w -x c config.vh) || exit 1; \
	expression=$$(printf '%s\n' "$$config" | awk -v name='$(1)' '\
		$$1 == "`define" && $$2 == name { \
			sub(/^[[:blank:]]*`define[[:blank:]]+[^[:blank:]]+[[:blank:]]+/, ""); \
			expression = $$0; count++; \
		} \
		END { if (count == 1 && expression ~ /^[[:blank:]0-9()+*\/%-]+$$/) print expression; }'); \
	test -n "$$expression" || exit 1; \
	value=$$(printf 'scale=20; (%s)\n' "$$expression" | BC_LINE_LENGTH=0 bc) || exit 1; \
	printf '%s\n' "$$value" | awk '/^[0-9]+(\.0+)?$$/ && $$0 >= 4 && $$0 <= 268435456 { \
		size = $$0 + 0; \
		while (size % 2 == 0) size /= 2; \
		if (size == 1) printf "%d\n", $$0; \
	}'),$(error Invalid $(1) in config.vh. Define it once using integer arithmetic that yields a power of two between 4 and 268435456 bytes))
endef

imem_size = $(call read_memory_size,IMEM_SIZE)
dmem_size = $(call read_memory_size,DMEM_SIZE)

prog:
	mkdir -p build
	$(GCC) $(PROG_CFLAGS) -march=rv32im -mabi=ilp32 -nostartfiles \
		-Wl,--defsym,IMEM_SIZE=$(imem_size) \
		-Wl,--defsym,DMEM_SIZE=$(dmem_size) \
		-Iapp -Tapp/link.ld $(PROG_LDFLAGS) -o build/main.elf app/crt0.s app/*.c *.c
	$(MAKE) initf

initf:
	$(OBJDUMP) -D build/main.elf > build/main.dump
	$(OBJCOPY) -O binary --only-section=.text build/main.elf build/memi.bin.tmp; \
	$(OBJCOPY) -O binary --only-section=.data \
						 --only-section=.rodata \
						 --only-section=.bss \
						 build/main.elf build/memd.bin.tmp; \
	for suf in i d; do \
		if [ "$$suf" = "i" ]; then \
			mem_size=$(imem_size); \
		else \
			mem_size=$(dmem_size); \
		fi; \
		dd if=build/mem$$suf.bin.tmp of=build/mem$$suf.bin conv=sync bs=$$mem_size; \
		rm -f build/mem$$suf.bin.tmp; \
		hexdump -v -e '1/4 "%08x\n"' build/mem$$suf.bin > build/mem$$suf.32.hex; \
		tmp_IFS=$$IFS; IFS= ; \
		cnt=0; \
		{ \
			echo "initial begin"; \
			while read -r line; do \
				echo "    $${suf}mem[$$cnt] = 32'h$$line;"; \
				cnt=$$((cnt + 1)); \
			done < build/mem$$suf.32.hex; \
			echo "end"; \
		} > mem$$suf.txt; \
		IFS=$$tmp_IFS; \
	done

run:
	./obj_dir/top

drun:
	./obj_dir/top | build/dispemu 1

TCL_ARG := $(if $(filter 1,$(USE_HLS)),--hls,)
bit:
	@if [ ! -f memi.txt ] || [ ! -f memd.txt ]; then \
		echo "Please run 'make prog' first."; \
		exit 1; \
	fi
	@if [ ! -f build.tcl ]; then \
		echo "Please run 'make init' first."; \
		exit 1; \
	fi
ifeq ($(FPGA_APP),gowin)
	@test -x "$(GOWIN_SH)" || { \
		echo "Gowin shell not found: $(GOWIN_SH)"; \
		exit 1; \
	}
	@if [ ! -f main.cst ] || [ ! -f main.sdc ] || [ ! -f main.gsc ]; then \
		echo "Please run 'make init TARGET=$(TARGET)' first."; \
		exit 1; \
	fi
	env LD_PRELOAD="$(GOWIN_PRELOAD)" \
		GOWIN_IDE="$(GOWIN_IDE)" \
		LD_LIBRARY_PATH="$(GOWIN_LIB_PATH)" \
		"$(GOWIN_SH)" build.tcl
	@test -f gowin/main/impl/pnr/main.fs || { \
		echo "Gowin bitstream was not generated."; \
		exit 1; \
	}
	mkdir -p build
	cp --remove-destination gowin/main/impl/pnr/main.fs build/main.fs
	chmod u+w build/main.fs
else
	@test -x "$(VIVADO)" || { \
		echo "Vivado not found: $(VIVADO)"; \
		exit 1; \
	}
	$(VIVADO) -mode batch -source build.tcl -tclargs $(TCL_ARG)
	cp vivado/main.runs/impl_1/main.bit build/.
	@if [ -f vivado/main.runs/impl_1/main.ltx ]; then \
		cp -f vivado/main.runs/impl_1/main.ltx build/.; \
	fi
endif

conf:
ifeq ($(FPGA_APP),gowin)
	@if [ ! -f build/main.fs ]; then \
		echo "Please run 'make bit' first."; \
		exit 1; \
	fi
	@test -x "$(GOWIN_PROGRAMMER)" || { \
		echo "Gowin programmer not found: $(GOWIN_PROGRAMMER)"; \
		exit 1; \
	}
	env LD_LIBRARY_PATH="$(GOWIN_PROGRAMMER_DIR)" \
		"$(GOWIN_PROGRAMMER)" \
		--device "$(GOWIN_DEVICE)" \
		--operation_index 2 \
		--fsFile "$(abspath build/main.fs)" \
		--output "$(abspath build/programmer.log)"
else
	@if [ ! -f build/main.bit ]; then \
		echo "Please run 'make bit' first."; \
		exit 1; \
	fi
	@test -x "$(VIVADO)" || { \
		echo "Vivado not found: $(VIVADO)"; \
		exit 1; \
	}
	$(VIVADO) -mode batch -source scripts/prog_dev.tcl
endif

vpp:
	sed -i -E 's/^[[:space:]]*#?[[:space:]]*(part=)/# \1/' $(HLS_CFG)
	sed -i -E 's/^# (part=$(HLS_PART))$$/\1/' $(HLS_CFG)
	@test "$$(grep -c '^part=' $(HLS_CFG))" -eq 1
	$(VPP) -c --mode hls --config $(HLS_CFG) --work_dir vitis
	if [ -d cfu ]; then rm -rf cfu; fi
	mkdir -p cfu
	cp vitis/hls/impl/verilog/*.v cfu/.
	cp -f vitis/hls/impl/verilog/*.tcl cfu/. 2>/dev/null || true

hls-sim:
	make prog
	tmp_files=""; \
	for src in cfu/*.v; do \
		tmp="cfu/.sim_$$(basename "$$src")"; \
		cp "$$src" "$$tmp"; \
		perl -pi -e 's/#0[ \t]+//' "$$tmp"; \
		tmp_files="$$tmp_files $$tmp"; \
	done; \
	trap 'rm -f $$tmp_files' EXIT; \
	$(RTLSIM) --binary --trace --top-module top -DUSE_HLS -Icfu --Wno-TIMESCALEMOD --Wno-WIDTHTRUNC --Wno-WIDTHEXPAND -o top *.v $$tmp_files

init:
	@if [ "$(FPGA_APP)" = "gowin" ]; then \
		cp constr/$(TARGET).cst main.cst; \
		cp constr/$(TARGET).sdc main.sdc; \
		cp constr/gowin_memory.gsc main.gsc; \
	else \
		cp constr/$(TARGET).xdc main.xdc; \
	fi
	cp constr/build_$(TARGET).tcl build.tcl

clean:
	rm -rf obj_dir rvcpu-32im* vivado* gowin .Xil vitis*

reset-hard:
	rm -rf obj_dir build rvcpu-32im* sample1.txt vivado* gowin .Xil build.tcl main.xdc main.cst main.sdc main.gsc memi.txt memd.txt
