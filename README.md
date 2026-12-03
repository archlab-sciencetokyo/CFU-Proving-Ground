# CFU Proving Ground
CFU Proving Ground is a hardware-software co-design environment for FPGAs based on the RISC-V architecture.
This enables agile development of ASIPs (Application-Specific Integrated Products) through a soft processor supporting the RV32IM instruction set, an RTL-based design flow, and a CFU (Custom Function Unit), which is a resource-efficient ALU-based accelerator.

For information on how to create and use Custom Function Units (CFUs), please see [CFU Implementation Guide](cfu.md).

The recommended OS is Ubuntu Linux.
This project has been verified using Vivado **2025.2** and Gowin EDA **v 1.9.12**.

All changelogs are described in [CHANGELOG.md](CHANGELOG.md).

## Step (1) : Install the required software

If you are using [ACRi Room](https://gw.acri.c.titech.ac.jp/wp/), these software are already installed and you can skip this step.

For RTL simulation, install Verilator version 5 if it is not installed.
See the [Verilator website](https://www.veripool.org/verilator/) for more information.

As an FPGA development tool, install Vivado **2025.2** or Gowin EDA **v 1.9.12** if it is not installed.
See the  [Vivado site](https://www.amd.com/ja/products/software/adaptive-socs-and-fpgas/vivado.html) or [Gowin site](https://www.gowinsemi.com/en/support/home/) for more information.

Our display simulator uses libcairo-deb package, please install it with the following command.
```
$ sudo apt -y install libcairo-dev
```

Please install the RISC-V compiler with the following commands. Installing the compiler can take a long time, so if you don't need it, just skip this.
```
$ sudo apt -y install autoconf automake autotools-dev curl python3 libmpc-dev
$ sudo apt -y install libmpfr-dev libgmp-dev gawk build-essential bison flex texinfo
$ sudo apt -y install gperf libtool patchutils bc zlib1g-dev libexpat-dev
$ git clone https://github.com/riscv-collab/riscv-gnu-toolchain
$ cd riscv-gnu-toolchain
$ ./configure prefix=/tools/cad/riscv/rv32ima --with-arch=rv32ima --with-abi=ilp32
$ make
```

## Step (2) : Clone the repository and edit the environment variables

Please clone this repository with the following command.
```
$ git clone https://github.com/archlab-sciencetokyo/CFU-Proving-Ground
```

Open and edit the `Makefile` on the CFU-Proving-Ground directory to specify proper absolute paths.

If you are using [ACRi Room](https://gw.acri.c.titech.ac.jp/wp/), these paths are already set correctly and you do not need to change them.

| variable   |  path to                     |
| -----------| -----------------------------|
| GCC        | riscv32-unknown-elf-gcc      |
| GPP        | riscv32-unknown-elf-g++      |
| OBJCOPY    | riscv32-unknown-elf-objcopy  |
| OBJDUMP    | riscv32-unknown-elf-objdump  |
| VIVADO     | vivado                       |
| RTLSIM     | verilator                    |

### Gowin EDA environment variables

To build and program Tang Nano 9K or 20K, specify the installation
directories of Gowin EDA and Gowin Programmer.

For example, if they are installed under `$HOME/gowin`, set the
following environment variables:

```bash
export GOWIN_IDE="$HOME/gowin/IDE"
export GOWIN_PROGRAMMER_DIR="$HOME/gowin/Programmer/bin"
```

The Makefile derives the following paths from these variables:
| variable | description |
|---|---|
| `GOWIN_SH` | Gowin command-line shell (`$GOWIN_IDE/bin/gw_sh`) |
| `GOWIN_LIB_PATH` | Gowin EDA library directory (`$GOWIN_IDE/lib`) |
| `GOWIN_PROGRAMMER` | Gowin Programmer CLI (`$GOWIN_PROGRAMMER_DIR/programmer_cli`) |
| `GOWIN_DEVICE` | Programmer device name; `GW1NR-9C` for 9K, `GW2AR-18C` for 20K |

On the verified Ubuntu x86-64 environment, Gowin EDA requires the
system FreeType library to be preloaded:

```bash
export GOWIN_PRELOAD=/usr/lib/x86_64-linux-gnu/libfreetype.so.6
```

The path may differ depending on the Linux distribution and CPU
architecture. Use ldconfig -p | grep libfreetype.so.6 to locate the
library. If Gowin EDA runs without the preload workaround, this
variable can be left empty.

### Operating clock frequency

Set `CLK_FREQ_MHZ` in `config.vh` to the desired operating frequency in MHz.
For Tang Nano 9K and 20K, use a positive integer literal. Both targets read
this setting on each `make bit` and generate an rPLL from the onboard
27 MHz oscillator. The build accepts only exact frequencies that satisfy
the device's divider, PFD, VCO, and output frequency limits; it stops with
an error instead of rounding an unsupported frequency. For example, 75,
108, and 135 MHz can be generated. The current setting of 160 MHz cannot
be generated exactly by this rPLL configuration; change it to a supported
value before building a Tang Nano target. Use 75 MHz to retain the previous
Gowin operating frequency.

PLL frequency generation does not guarantee that the whole design meets
timing at that frequency. Check the placement and routing timing report.
The `.sdc` input clock remains 27 MHz regardless of `CLK_FREQ_MHZ`.
After updating to this build flow, rerun `make init TARGET=<board>` once
to refresh `build.tcl`.

The clock configuration tests run without Gowin EDA:

```bash
tclsh tests/gowin_pll.test
```

## Step (3) : RTL simulation of main.c on a RISC-V processor with display emulator
This project uses Verilator and a custom display emulator.
The following command is used to compile the project.
```
$ cd CFU-Proving-Ground
$ make
```

The simulation with the display emulator is executed with the following command.
```
$ make drun
```

![sim](figures/sim.png)

The simulation will not finish. Please press Ctrl + C in the terminal to end the simulation.

## Step (4) : Run the RISC-V processor on an FPGA board

Program builds remove unused functions and data by default using
`-ffunction-sections -fdata-sections -Wl,--gc-sections`. The linker script
retains `.text.init` so startup code is preserved. `PROG_CFLAGS` and
`PROG_LDFLAGS` can override these defaults. Functions referenced only by
hardware or assembly require explicit linker retention when necessary.

Memory initialization files `memi.txt` and `memd.txt` are compiled from `main.c` with the following command.
```
$ make prog
```

Select the board using `TARGET` in `Makefile`, or pass `TARGET` on the command line.

| Board | TARGET |
|---|---|
| Arty A7 | `arty_a7` |
| Nexys A7 | `nexys_a7` |
| Cmod A7 | `cmod_a7` |
| Tang Nano 9K | `tangnano9k` |
| Tang Nano 20K | `tangnano20k` |

Adjust `IMEM_SIZE` and `DMEM_SIZE` in `config.vh` to fit the application
and the selected FPGA. `make prog` synchronizes `app/link.ld` with these
values; selecting a board does not change the memory sizes automatically.

Copy build.tcl and the appropriate constraint files using the following command.
Vivado targets use `main.xdc`, while Tang Nano 9K and 20K use both `main.cst` and `main.sdc`.
Run this initialization after selecting a target and whenever the target changes.
```
$ make init
```

Generate a bitstream file with the following command:
```
$ make bit
```
For Vivado targets, the generated bitstream is copied to `build/main.bit`.
For Tang Nano 9K and 20K, it is copied to `build/main.fs`.
Configure and run the FPGA with `make conf` (see below).
Pass the same `TARGET` to `make init`, `make bit`, and `make conf`.
For example, for Tang Nano 9K:

```bash
make init TARGET=tangnano9k
make prog
make bit TARGET=tangnano9k
make conf TARGET=tangnano9k
```
When the FPGA is configured, an application displays many random characters, similar to the simulation.

> [!NOTE]
> Note that a mini display (ST7789 TFT LCD) should be appropriately connected to the Pmod JC of Arty A7-35T FPGA board.
> ![arty](figures/arty.JPG)
> This [site](https://github.com/kisek/fpga_arty_a7_st7789) will explain the way to connect a mini display to Arty A7-35T FPGA board.
>
> For Nexys A7, connect to JXADC.
> ![nexys](figures/nexys.JPEG)
>
> For Tang Nano 20K, connect the ST7789 TFT LCD as shown below, using the pin assignments in `constr/tangnano20k.cst`.
> ![Tang Nano 20K with ST7789 TFT LCD](figures/tangnano.jpeg)
>

For each board, connect the ST7789 signals according to its constraint file
in `constr/` (`.xdc` for Vivado, `.cst` for Gowin). Adjust the assignments
to match the actual wiring, then rerun `make init`. The Tang Nano targets
have no LCD CS output, so connect LCD CS to GND for continuous selection.

## Memory Map
The default memory map is shown below.
The sizes of instruction memory and data memory can be changed in `config.vh`.
At the start of `make prog`, `app/link.ld` memory lengths are automatically
synchronized with `IMEM_SIZE` and `DMEM_SIZE` in `config.vh`.

| addr   |  description                     |
| -----------| -----------------------------|
| 0x00000000 - 0x00007FFF | 32KiB Instruction Memory     |
| 0x10000000 - 0x10003FFF | 16KiB Data Memory            |
| 0x20000000 - 0x2000FFFF | 64KiB Video Memory    |
| 0x40000000 | performance counter control (0: reset, 1: start, 2: stop)|
| 0x40000004 | mcycle                  |
| 0x40000008 | mcycleh                 |
| 0x80000000 | tohost (reserved) |

## Write a bitstream
When using the Vivado Hardware Server, you can use `scripts/prog_dev.tcl`.

In `scripts/prog_dev.tcl`, please specify the IP ADDRESS and PORT number of the host where the Vivado Hardware Server is running.
Once the specification is complete, you can write the bitstream to the board with `make conf`.

For Tang Nano 9K and 20K, `make conf` uses Gowin Programmer CLI to write
`build/main.fs` to the FPGA SRAM. The configuration is lost when the
board is powered off.

## How to Modify Memory Size?
Set the memory sizes in `config.vh`, then run `make prog` to synchronize
the linker script and regenerate the program and memory initialization files.

### Hardware Side
On the hardware side, you can change the memory size by modifying the `config.vh` file.
The unit is in bytes.
For example, if you want to use 64KiB of DMEM (Data Memory), you would set: `` `define DMEM_SIZE (64*1024) ``

```verilog
// ram
`define IMEM_SIZE (32*1024) // instruction memory size in byte
`define DMEM_SIZE (16*1024) // data memory size in byte
```

### Software Side
The compiler uses the memory lengths in `app/link.ld`. At the start of
`make prog`, `scripts/sync_link_memory.sh` checks both sizes in `config.vh`
and updates the corresponding `LENGTH` values only when they differ. The
stack starts at the end of DMEM through `_fstack`. Invalid sizes or an
unrecognized linker memory layout stop the build before compilation.
Sizes must be powers of two of at least four bytes; use integer arithmetic
such as `(16*1024)`. Leave enough DMEM for static data and the stack; this
synchronization does not verify stack usage.

The synchronized values appear in the `MEMORY` section of `app/link.ld`.

For example, `(64*1024)` for `DMEM_SIZE` produces
`dmem : ORIGIN = 0x10000000, LENGTH = 0x00010000`.
```
MEMORY {
    imem : ORIGIN = 0x00000000, LENGTH = 0x00008000
    dmem : ORIGIN = 0x10000000, LENGTH = 0x00004000
}
```
> [!NOTE]
> Even if FPGA board has sufficient Block RAM, you might be unable to generate a bitstream in Vivado when you increase the size of the `dmem`.
> This is likely because the `dmem` description does not adhere to the Vivado User Guide.
