// SPDX-License-Identifier: GPL-3.0-or-later
`timescale 1ns/1ps
// This suite drives the CPU pins with a test double. It tests the real wrapper
// memory/autoconfig/DTACK boundary, not the FX68K instruction implementation.
module fx68k (
    input clk, enPhi1, enPhi2, extReset, pwrUp, HALTn, DTACKn, VPAn, BERRn, BRn, BGACKn,
    input IPL0n, IPL1n, IPL2n,
    input [15:0] iEdb,
    output reg oRESETn = 1, eRWn = 1, ASn = 1, LDSn = 1, UDSn = 1,
    output reg FC0 = 0, FC1 = 1, FC2 = 1,
    output reg [15:0] oEdb = 0,
    output reg [23:1] eab = 0
);
endmodule
module cpu_wrapper_tb;
    reg clk = 0;
    always #5 clk = ~clk;
    reg reset = 0, ramready = 0, chip_dtack = 1, ph1 = 0, ph2 = 0;
    reg [2:0] fastramcfg = 0;
    wire ramsel, chip_as, z2ram_ena, toccata_ena, a2065_ena, z3ram_ena0, z3ram_ena1;
    wire fastchip_sel, chip_long, ramlong1, ramshared;
    wire [28:1] ramaddr;
    cpu_wrapper dut (
        .clk(clk), .reset(reset), .ph1(ph1), .ph2(ph2), .cpucfg(5'h1f),
        .ntsc(1'b0), .fastramcfg(fastramcfg), .cachecfg(3'b111), .bootrom(1'b1),
        .chip_dout(16'h5abc), .chip_dtack(chip_dtack), .chip_ipl(3'b111), .chip32_en(1'b1),
        .chip_dout2(16'hffff), .fastchip_dout(16'hffff), .fastchip_selack(1'b1), .fastchip_ready(1'b1),
        .ramdout(16'h1234), .ramdout2(16'hbeef), .ramready(ramready), .ramdout_hi(16'hffff), .ramready_l(1'b1),
        .cdtv_mode(1'b1), .cdtv_din(16'hffff), .cdtv_selack(1'b1), .ar_on(1'b0),
        .ramsel(ramsel), .ramaddr(ramaddr), .chip_as(chip_as), .z2ram_ena(z2ram_ena),
        .toccata_ena(toccata_ena), .a2065_ena(a2065_ena), .z3ram_ena0(z3ram_ena0), .z3ram_ena1(z3ram_ena1),
        .fastchip_sel(fastchip_sel), .chip_long(chip_long), .ramlong1(ramlong1), .ramshared(ramshared)
    );
    task tick;
        @(posedge clk); #1;
    endtask
    task idle;
        @(negedge clk);
        dut.cpu_inst_o.ASn = 1; dut.cpu_inst_o.UDSn = 1; dut.cpu_inst_o.LDSn = 1;
        tick();
    endtask
    task access(input [23:0] address, input rd);
        idle();
        @(negedge clk);
        dut.cpu_inst_o.eab = address[23:1];
        dut.cpu_inst_o.eRWn = rd;
        dut.cpu_inst_o.ASn = 0; dut.cpu_inst_o.UDSn = 0; dut.cpu_inst_o.LDSn = 0;
        #1;
    endtask
    task check_address(input [23:0] address, input selected);
        access(address, 1);
        if (ramsel !== selected || chip_as !== selected)
            $fatal(1,"wrong RAM/chip decode at %h",address);
        if (selected) begin
            if (ramaddr !== {1'b1,5'b0,address[22:1]}) $fatal(1,"DDR FastRAM address moved");
            if (dut.cpu_inst_o.iEdb !== 16'hbeef) $fatal(1,"FastRAM read data source");
        end
    endtask
    task reboot(input [2:0] size);
        idle();
        @(negedge clk); reset = 0; fastramcfg = size;
        repeat (3) tick();
        @(negedge clk); reset = 1;
        tick();
    endtask
    initial begin
        reboot(0);
        access(24'he80000,1);
        if (dut.cpu_inst_o.iEdb !== 16'h5abc) $fatal(1,"unexpected Autoconfig device without FastRAM");
        check_address(24'h200000,0);
        for (integer size = 1; size < 8; size = size + 1) begin
            reboot(size[2:0]);
            access(24'he80000,1);
            if (dut.cpu_inst_o.iEdb !== 16'heabc) $fatal(1,"wrong Autoconfig board type");
            access(24'he80002,1);
            case (size)
                1: if (dut.cpu_inst_o.iEdb[15:12] !== 4'h6) $fatal(1,"2 MB descriptor");
                2: if (dut.cpu_inst_o.iEdb[15:12] !== 4'h7) $fatal(1,"4 MB descriptor");
                default: if (dut.cpu_inst_o.iEdb[15:12] !== 4'h0) $fatal(1,"8 MB descriptor/clamp");
            endcase
            check_address(24'h200000,0);
            access(24'he80048,0); tick();
            if (z2ram_ena !== 1'b1) $fatal(1,"FastRAM not configured");
            access(24'he80000,1);
            if (dut.cpu_inst_o.iEdb !== 16'h5abc) $fatal(1,"extra Autoconfig device exposed");
            check_address(24'h200000,1);
            check_address(24'h9ffffe,1);
            check_address(24'h1ffffe,0);
            check_address(24'ha00000,0);
            check_address(24'hc00000,0);
            check_address(24'hdff000,0);
            check_address(24'hdd4000,0);
            check_address(24'hf80000,0);
        end
        check_address(24'h200000,1);
        ramready = 0; #1;
        if (dut.cpu_inst_o.DTACKn !== 1) $fatal(1,"premature FastRAM DTACK");
        ramready = 1; #1;
        if (dut.cpu_inst_o.DTACKn !== 0) $fatal(1,"FastRAM DTACK missing");
        check_address(24'hbfe001,0);
        chip_dtack = 1; ph1 = 1; ph2 = 0; #1;
        if (dut.cpu_inst_o.DTACKn !== 1 || dut.cpu_inst_o.enPhi1 !== 1)
            $fatal(1,"CIA/DMA wait or CPU clock altered");
        chip_dtack = 0; #1;
        if (dut.cpu_inst_o.DTACKn !== 0) $fatal(1,"chip DTACK lost");
        if ({toccata_ena,a2065_ena,z3ram_ena0,z3ram_ena1,fastchip_sel,chip_long,ramlong1,ramshared} !== 8'd0)
            $fatal(1,"excluded peripheral/memory path enabled");
        $display("PASS Classic CPU wrapper: 24-bit map, FastRAM Autoconfig, DDR translation, DTACK, excluded devices");
        $finish;
    end
    initial #100000 $fatal(1,"timeout");
endmodule
