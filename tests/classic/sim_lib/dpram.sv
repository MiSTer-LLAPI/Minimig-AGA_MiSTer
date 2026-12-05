// SPDX-License-Identifier: GPL-3.0-or-later
// Based on rtl/sim/system/sim_lib/dpram.sv. tri0/tri1 supply the same
// default inputs on simulators without SystemVerilog default input support.
// Simulation model of bram.vhd's dpram (altsyncram BIDIR_DUAL_PORT, one
// clock, both ports' addresses and writes registered under their clock
// enables, outputs unregistered, the new data on a same-port read during a
// write, all ones while CS is low).  Only for Verilator; Quartus builds
// bram.vhd.

module dpram
#(
	parameter addr_width    = 8,
	parameter data_width    = 8,
	parameter mem_init_file = " "
)
(
	input                       clock,

	input      [addr_width-1:0] address_a,
	input tri0      [data_width-1:0] data_a,
	input tri1                       enable_a,
	input tri0                       wren_a,
	output     [data_width-1:0] q_a,
	input tri1                       cs_a,

	input tri0      [addr_width-1:0] address_b,
	input tri0      [data_width-1:0] data_b,
	input tri1                       enable_b,
	input tri0                       wren_b,
	output     [data_width-1:0] q_b,
	input tri1                       cs_b
);

reg [data_width-1:0] mem [0:(1<<addr_width)-1];
reg [addr_width-1:0] ra, rb;

initial begin : init
	integer i;
	for (i = 0; i < (1<<addr_width); i = i + 1) mem[i] = '0;
end

always @(posedge clock) begin
	if (enable_a) begin
		ra <= address_a;
		if (wren_a & cs_a) mem[address_a] <= data_a;
	end
	if (enable_b) begin
		rb <= address_b;
		if (wren_b & cs_b) mem[address_b] <= data_b;
	end
end

assign q_a = cs_a ? mem[ra] : '1;
assign q_b = cs_b ? mem[rb] : '1;

endmodule
