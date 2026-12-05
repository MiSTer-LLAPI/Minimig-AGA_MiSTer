//--------------------------------------------------------------------------//
//--------------------------------------------------------------------------//
//                                                                          //
// Copyright (c) 2009-2011 Tobias Gubener                                   //
// Copyright (c) 2017-2019 Alexey Melnikov                                  //
// Subdesign fAMpIGA by TobiFlex                                            //
//                                                                          //
// This is the cpu wrapper to generate 68K Bus signals                      //
// and configure Zorro cards                                                //
//                                                                          //
// This source file is free software: you can redistribute it and/or modify //
// it under the terms of the GNU General Public License as published        //
// by the Free Software Foundation, either version 3 of the License, or     //
// (at your option) any later version.                                      //
//                                                                          //
// This source file is distributed in the hope that it will be useful,      //
// but WITHOUT ANY WARRANTY; without even the implied warranty of           //
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the            //
// GNU General Public License for more details.                             //
//                                                                          //
// You should have received a copy of the GNU General Public License        //
// along with this program.  If not, see <http://www.gnu.org/licenses/>.    //
//                                                                          //
//--------------------------------------------------------------------------//
//--------------------------------------------------------------------------//

module cpu_wrapper
(
	input             reset,
	output reg        reset_out,

	input             clk,
`ifdef AMIGA_CLASSIC_NUKED
    input             clk_fast,
    input             clk_7,
    input             clk_7_next,
`endif
	input             ph1,
	input             ph2,

	input       [4:0] cpucfg,
	input             ntsc,
	input       [2:0] fastramcfg,
	input       [2:0] cachecfg,
	input             bootrom,

	output reg [23:1] chip_addr,
	input      [15:0] chip_dout,
	output reg [15:0] chip_din,
	output reg        chip_as,
	output reg        chip_uds,
	output reg        chip_lds,
	output reg        chip_rw,
	input             chip_dtack,
	input       [2:0] chip_ipl,
	input             chip32_en,
	output reg        chip_long,
	output reg [15:0] chip_din2,
	input      [15:0] chip_dout2,

	input      [15:0] fastchip_dout,
	output reg        fastchip_sel,
	output            fastchip_lds,
	output            fastchip_uds,
	output            fastchip_rnw,
	output reg        fastchip_lw,
	input             fastchip_selack,
	input             fastchip_ready,

	output            ramsel,
	output     [28:1] ramaddr,
	output     [15:0] ramdin,
	input      [15:0] ramdout,
	input      [15:0] ramdout2,
	input             ramready,
	output            ramlds,
	output            ramuds,
	output            ramshared,

	output            toccata_ena,
	output reg  [7:0] toccata_base,

	output            a2065_ena,
	output reg  [7:0] a2065_base,

	input             cdtv_mode,
	output reg  [7:0] cdtv_base,

	input             ar_on,         // the Action Replay is fitted ($A80000-$AFFFFF through the chip bus)
	output reg        ar_fetch = 0,  // an instruction fetch outside $A80000-$AFFFFF (one clock)

	input      [15:0] cdtv_din,
	input             cdtv_selack,

	output reg  [1:0] cpustate,
	output reg  [3:0] cacr,
	output reg [31:0] nmi_addr,

	output reg        z2ram_ena,
	output reg  [4:0] z3ram_base0,
	output reg        z3ram_ena0,
	output reg  [3:0] z3ram_base1,
	output reg        z3ram_ena1,

	output            ramlong1,
	output     [15:0] ramdin_lo,
	input      [15:0] ramdout_hi,
	input             ramready_l,
	output            dcache_sw_en
);

// Amiga Classic: the external port list stays compatible with the Minimig
// memory/chipset integration. Only a 24-bit, 16-bit-bus 68000 is instantiated.
// This transparent memory-controller cache setting is the original FX68K
// baseline setting; it does not add architectural 68020/68030 cache registers.
assign dcache_sw_en = 1'b1;

wire [15:0] cpu_dout_o;
wire [23:1] cpu_addr_o;
wire  [2:0] fc_o;
wire        wr_o;
wire        as_o;
wire        uds_o;
wire        lds_o;
wire        reset_out_o;

// FastRAM is the existing 24-bit Autoconfig RAM window. Its physical backing
// remains in DDR, with exactly the same address translation as Minimig.
wire sel_z2ram = (cpu_addr_o[23] ^ |cpu_addr_o[22:21]) && z2ram_ena;
assign ramsel = ~as_o && sel_z2ram;
assign ramaddr = {sel_z2ram, 5'b00000, cpu_addr_o[22:1]};
assign ramdin = cpu_dout_o;
assign ramlds = lds_o;
assign ramuds = uds_o;
assign ramshared = 1'b0;
assign ramlong1 = 1'b0;
assign ramdin_lo = 16'd0;

reg [1:0] ac_memcard;
reg [3:0] autocfg_data;
wire sel_autoconfig = (cpu_addr_o[23:16] == 8'hE8) && (ac_memcard != 0);
wire [15:0] cpu_din = ramsel ? ramdout2 :
                      {sel_autoconfig ? autocfg_data : chip_dout[15:12], chip_dout[11:0]};

always @* begin
    reset_out = reset_out_o;
    cpustate = as_o ? 2'b01 : ~{wr_o, wr_o};
    cacr = 4'b0001;
    nmi_addr = 32'h0000007c;
    chip_as = ramsel | as_o;
    chip_rw = wr_o;
    chip_uds = uds_o;
    chip_lds = lds_o;
    chip_addr = cpu_addr_o;
    chip_din = cpu_dout_o;
    chip_long = 1'b0;
    chip_din2 = 16'd0;
    fastchip_sel = 1'b0;
    fastchip_lw = 1'b0;
    toccata_base = 8'd0;
    a2065_base = 8'd0;
    cdtv_base = 8'd0;
    z3ram_base0 = 5'd0;
    z3ram_base1 = 4'd0;
    z3ram_ena0 = 1'b0;
    z3ram_ena1 = 1'b0;
end
assign fastchip_lds = 1'b1;
assign fastchip_uds = 1'b1;
assign fastchip_rnw = 1'b1;
assign toccata_ena = 1'b0;
assign a2065_ena = 1'b0;

// CPU implementation boundary. Experimental CPUs must retain these pins and
// the existing Amiga bridge arbitration; genuine chip/CIA waits remain waits.
`ifdef AMIGA_CLASSIC_NUKED
classic_nuked_adapter cpu_inst_o(
 .clk_fast(clk_fast),.clk_7(clk_7),.clk_7_next(clk_7_next),
 .reset_n(reset),.dtack_n(ramsel ? ~ramready : chip_dtack),
 .ipl_n(chip_ipl),.data_in(cpu_din),.address(cpu_addr_o),
 .data_out(cpu_dout_o),.as_n(as_o),.uds_n(uds_o),.lds_n(lds_o),
 .rw(wr_o),.reset_out_n(reset_out_o),.fc(fc_o),.e_clk(),.halt_n()
);
`elsif AMIGA_CLASSIC_JTFRAME
wire jt_phi1,jt_phi2,jt_dtack;
classic_jtframe_phase_fence phase_fence(
 .clk(clk),.rst(~reset),.nominal_phi1(ph1),.nominal_phi2(ph2),
 .ASn(as_o),.DSn({uds_o,lds_o}),.RnW(wr_o),.fast_select(sel_z2ram),
 .fast_busy(~ramready),.chip_dtack_n(chip_dtack),
 .phi1(jt_phi1),.phi2(jt_phi2),.dtack_n(jt_dtack),
 .realigning(),.artificial_active(),.fallback_active()
);
jtframe_m68k cpu_inst_o(
 .clk(clk),.rst(~reset),.cpu_cen(jt_phi1),.cpu_cenb(jt_phi2),
 .BERRn(1'b1),.VPAn(~&fc_o),.BGACKn(1'b1),.HALTn(1'b1),
 .RESETn(reset_out_o),.eab(cpu_addr_o),.ASn(as_o),.LDSn(lds_o),.UDSn(uds_o),.eRWn(wr_o),
 .DTACKn(jt_dtack),.iEdb(cpu_din),.oEdb(cpu_dout_o),
 .BRn(1'b1),.BGn(),.IPLn(chip_ipl),.FC(fc_o)
);
`else
fx68k cpu_inst_o
(
    .clk(clk),
    .enPhi1(ph1),
    .enPhi2(ph2),
    .extReset(~reset),
    .pwrUp(~reset),
    .oRESETn(reset_out_o),
    .HALTn(1'b1),
    .eRWn(wr_o),
    .ASn(as_o),
    .LDSn(lds_o),
    .UDSn(uds_o),
    .DTACKn(ramsel ? ~ramready : chip_dtack),
    .FC0(fc_o[0]),
    .FC1(fc_o[1]),
    .FC2(fc_o[2]),
    .VPAn(~&fc_o),
    .BERRn(1'b1),
    .BRn(1'b1),
    .BGACKn(1'b1),
    .IPL0n(chip_ipl[0]),
    .IPL1n(chip_ipl[1]),
    .IPL2n(chip_ipl[2]),
    .iEdb(cpu_din),
    .oEdb(cpu_dout_o),
    .eab(cpu_addr_o)
);
`endif

// Preserve the original Action Replay instruction-fetch notification.
reg as_o_d = 1'b1;
always @(posedge clk) begin
    as_o_d <= as_o;
    ar_fetch <= as_o_d & ~as_o & (fc_o[1:0] == 2'b10) &
                ~(cpu_addr_o[23:19] == 5'b10101);
end

// Only the 2/4/8 MB RAM board participates in Autoconfig. There are no
// emulated expansion sound/network cards and no Zorro III board in this core.
always @* begin
    autocfg_data = 4'b1111;
    if (ac_memcard != 0) begin
        case (cpu_addr_o[6:1])
            6'h00: autocfg_data = 4'b1110;
            6'h01: case (ac_memcard)
                2'd1: autocfg_data = 4'b0110; // 2 MB
                2'd2: autocfg_data = 4'b0111; // 4 MB
                default: autocfg_data = 4'b0000; // 8 MB
            endcase
            6'h02: autocfg_data = 4'b1010;
            6'h03: autocfg_data = 4'b1110;
            6'h08: autocfg_data = 4'b1111;
            6'h09: autocfg_data = 4'b1000;
            6'h0a: autocfg_data = 4'b0010;
            6'h0b: autocfg_data = 4'b0100;
            6'h13: autocfg_data = 4'b1110;
            default: ;
        endcase
    end
end

reg old_uds;
always @(posedge clk) begin
    old_uds <= uds_o;
    if (~reset | ~reset_out_o) begin
        ac_memcard <= fastramcfg[2] ? 2'd3 : fastramcfg[1:0];
        z2ram_ena <= 1'b0;
    end
    else if (sel_autoconfig && ~wr_o && ~uds_o && old_uds) begin
        if (cpu_addr_o[6:1] == 6'h24) begin
            z2ram_ena <= 1'b1;
            ac_memcard <= 2'd0;
        end
    end
end

endmodule
