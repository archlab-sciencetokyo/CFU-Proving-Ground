// Map the data memory, framebuffer and branch target buffer to BSRAM.
// Paths are relative to the top module and identify the RTL arrays.
INS "dmem/dmem" syn_ramstyle=block_ram;
INS "vmem/vmem" syn_ramstyle=block_ram;
INS "cpu/bimodal/btb" syn_ramstyle=block_ram;
