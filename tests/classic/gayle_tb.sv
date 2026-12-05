// SPDX-License-Identifier: GPL-3.0-or-later
`timescale 1ns/1ps
module gayle_tb;
    reg clk = 0;
    always #5 clk = ~clk;
    reg reset = 1, rd = 0, wr = 0;
    reg [23:1] addr = 0;
    reg [15:0] data_in = 0;
    reg [4:0] ide_address = 0;
    reg ide_write = 0, ide_read = 0;
    reg [15:0] ide_writedata = 0;
    wire [15:0] data_out, ide_readdata;
    wire [5:0] ide_req;
    wire irq, nrdy;
    gayle dut (
        .clk(clk), .reset(reset), .addr(addr), .data_in(data_in), .data_out(data_out),
        .rd(rd), .wr(wr), .sel_ide(1'b1), .sel_gayle(1'b0), .irq(irq), .nrdy(nrdy), .longword(1'b1),
        .ide_req(ide_req), .ide_address(ide_address), .ide_write(ide_write),
        .ide_writedata(ide_writedata), .ide_read(ide_read), .ide_readdata(ide_readdata)
    );
    task tick;
        @(posedge clk); #1;
    endtask
    task mgmt(input [4:0] a, input [15:0] d);
        @(negedge clk); ide_address = a; ide_writedata = d; ide_write = 1;
        tick();
        @(negedge clk); ide_write = 0;
        tick();
    endtask
    task cpu_write(input [23:0] a, input [15:0] d);
        @(negedge clk); addr = a[23:1]; data_in = d; wr = 1; rd = 0;
        tick(); tick();
        @(negedge clk); wr = 0;
        tick();
    endtask
    task cpu_read(input [23:0] a);
        @(negedge clk); addr = a[23:1]; rd = 1;
        tick(); tick();
    endtask
    task stop_read;
        @(negedge clk); rd = 0;
        tick();
    endtask
    initial begin
        repeat (4) tick();
        @(negedge clk); reset = 0;
        repeat (3) tick();
        mgmt(5'd6,16'h0009); // channel 0, master present
        mgmt(5'd5,16'h4400); // ready and interrupt pending
        cpu_write(24'hdaa000,16'h8000); // enable Gayle IDE interrupt
        if (irq !== 1) $fatal(1,"primary IDE interrupt absent");
        cpu_read(24'hda3018); // native CS2 alternate status
        if (data_out !== 16'h4000) $fatal(1,"CS2 does not address primary channel control block");
        if (irq !== 1) $fatal(1,"alternate status incorrectly acknowledges IRQ");
        stop_read();
        cpu_read(24'hda201c); // CS1 status acknowledges the same IRQ
        if (data_out !== 16'h4000 || irq !== 0) $fatal(1,"CS1 status/IRQ semantics");
        stop_read();
        // HPS management of the removed second channel must have no effect.
        mgmt(5'h15,16'h8000);
        @(negedge clk); ide_read = 1; ide_address = 5'h15;
        tick();
        if (ide_readdata !== 0 || ide_req[5:3] !== 0) $fatal(1,"second IDE channel exposed");
        @(negedge clk); ide_read = 0;
        cpu_read(24'hda3018);
        if (data_out !== 16'h4000) $fatal(1,"secondary management changed primary channel");
        stop_read();
        cpu_write(24'hda3018,16'h0200); // nIEN in native device control
        if (dut.ide0.disable_irq !== 1 || dut.ide0.io_32 !== 0)
            $fatal(1,"native device control/16-bit bus semantics");
        force dut.ide0_nodata = 1'b1;
        cpu_read(24'hda1000);
        if (nrdy !== 0) $fatal(1,"non-data CS2 register stalls on data FIFO");
        stop_read();
        cpu_read(24'hda2000);
        if (nrdy !== 1) $fatal(1,"data FIFO wait lost");
        release dut.ide0_nodata;
        $display("PASS Classic Gayle: one ATA channel, native CS1/CS2, status IRQ semantics, 16-bit transfers");
        $finish;
    end
    initial #100000 $fatal(1,"timeout");
endmodule
