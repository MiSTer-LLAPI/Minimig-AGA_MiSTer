// SPDX-License-Identifier: GPL-3.0-or-later
`timescale 1ns/1ps
module config_tb;
    reg clk = 0;
    always #5 clk = ~clk;
    reg reset = 1;
    reg ena = 0, strobe = 0;
    reg [15:0] din = 0;
    wire [7:0] memory_config;
    wire [5:0] chipset_config, ide_config;
    wire [4:0] cpu_config;
    wire [2:0] cache_config;
    wire bootrom;
    userio dut (
        .clk(clk), .reset(reset), .clk7_en(1'b1),
        .reg_address_in(8'd0), .data_in(16'd0), .pot_cnt_en(1'b0),
        ._fire0_dat(1'b1), ._fire1_dat(1'b1),
        ._joy1(16'hffff), ._joy2(16'hffff), .joy_ana1(16'd0), .joy_ana2(16'd0),
        .mouse_btn(3'd0), .kms_level(1'b0), .kbd_mouse_type(2'd0), .kbd_mouse_data(8'd0),
        .IO_ENA(ena), .IO_STROBE(strobe), .IO_DIN(din),
        .memory_config(memory_config), .chipset_config(chipset_config),
        .ide_config(ide_config), .cpu_config(cpu_config),
        .cache_config(cache_config), .bootrom(bootrom),
        .host_rdat(16'd0), .host_ack(1'b0)
    );
    task tick;
        @(posedge clk); #1;
    endtask
    task word(input [15:0] value);
        @(negedge clk); ena = 1; strobe = 1; din = value;
        tick();
    endtask
    task command(input [7:0] cmd, input [15:0] value);
        @(negedge clk); ena = 0; strobe = 0;
        tick(); word({8'd0,cmd}); word(value);
        @(negedge clk); ena = 0; strobe = 0;
        tick(); tick();
    endtask
    task apply_reset;
        @(negedge clk); reset = 1;
        repeat (3) tick();
        @(negedge clk); reset = 0;
        tick();
    endtask
    initial begin
        repeat (3) tick();
        @(negedge clk); reset = 0;
        // An old AGA/68030/large FastRAM/4xIDE configuration must not enable
        // hardware outside Classic. Changes apply at reset, as in Minimig.
        command(8'hf3, 16'hffff);
        command(8'hf4, 16'hffff);
        command(8'hf5, 16'hffff);
        command(8'hf8, 16'hffff);
        if (chipset_config !== 6'd0 || cpu_config !== 5'd0 || ide_config !== 6'd0)
            $fatal(1,"configuration changed before reset");
        if (memory_config[5:0] !== 6'h05 || memory_config[7] !== 1'b0)
            $fatal(1,"memory configuration changed before reset");
        apply_reset();
        if (chipset_config !== 6'b001010) $fatal(1,"OCS/ECS/PAL/NTSC policy");
        if (cpu_config !== 5'd0 || cache_config !== 3'd0) $fatal(1,"later CPU enabled");
        if (memory_config !== 8'h7f) $fatal(1,"large FastRAM did not clamp to 8 MB");
        if (ide_config !== 6'd7) $fatal(1,"second IDE channel enabled");
        // All supported 24-bit FastRAM settings survive unchanged.
        for (integer size = 0; size < 4; size = size + 1) begin
            command(8'hf5, (size << 4) | 16'h0005);
            command(8'hf3, (size & 1) ? 16'h0008 : 16'h0000);
            apply_reset();
            if (memory_config !== ((size << 4) | 8'h05)) $fatal(1,"native RAM setting changed");
            if (chipset_config !== ((size & 1) ? 6'd8 : 6'd0)) $fatal(1,"OCS/ECS selection lost");
        end
        // A short ROM transfer used to trigger the A1000 writable ROM path.
        @(negedge clk); ena = 0; strobe = 0; tick();
        word(16'h00f0); word(16'h0000); word(16'h0000); word(16'h00f8);
        word(16'h0000); word(16'h0012); word(16'h0034);
        @(negedge clk); ena = 0; strobe = 0;
        repeat (3) tick();
        if (bootrom !== 1'b0) $fatal(1,"A1000 writable ROM enabled");
        $display("PASS Classic host configuration: reset policy, OCS/ECS, 68000, RAM, one IDE channel, no WCS");
        $finish;
    end
    initial #100000 $fatal(1,"timeout");
endmodule
