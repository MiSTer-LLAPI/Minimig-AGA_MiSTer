// SPDX-License-Identifier: GPL-3.0-or-later
`timescale 1ns/1ps
// Regression for the CPU/chipset phase boundary. This connects the real
// Nuked adapter, amiga_clk and minimig_m68k_bridge to a small memory fixture.
// The ROM is self-contained; no Commodore or commercial test ROM is used.
// Default PHASE=2 uses ~c3, matching Minimig.sv. +PHASE=0 deliberately restores
// the former c1 phase and must fail: the CPU captures the previous bus word.
// PHASE=1 (~c1) and 3 (c3) are diagnostic alternatives, not product settings.
module nuked_bridge_tb;
    reg clk_fast = 0;
    always #5 clk_fast = ~clk_fast;
    reg clk_sys = 0;
    // Like the system PLL model, every clk_sys rising edge coincides with
    // a fast-clock rising edge. Four fast periods make one system period.
    initial begin
        #5;
        forever begin clk_sys = 1; #20; clk_sys = 0; #20; end
    end
    reg system_reset = 1;
    initial begin #200; system_reset = 0; end
    wire c1,c3,clk7_en,clk7n_en,cck;
    wire [9:0] eclk;
    amiga_clk amiga_clock(.clk_28(clk_sys),.reset_n(!system_reset),
        .c1(c1),.c3(c3),.clk7_en(clk7_en),.clk7n_en(clk7n_en),.cck(cck),.eclk(eclk));
    integer phase_mode = 2;
    initial if (!$value$plusargs("PHASE=%d",phase_mode)) phase_mode=2;
    wire clk_7_next = phase_mode == 0 ? c1 : phase_mode == 1 ? ~c1 : phase_mode == 2 ? ~c3 : c3;
    reg clk_7 = 0;
    always @(posedge clk_fast) clk_7 <= clk_7_next;

    reg reset_n = 0;
    wire dtack_n;
    reg [2:0] ipl_n = 3'b111;
    wire [23:1] address;
    wire [15:0] data_out;
    wire as_n, uds_n, lds_n, rw, reset_out_n, e_clk, halt_n;
    wire [2:0] fc;
    reg [15:0] memory [0:4095];
    wire [23:0] byte_address = {address, 1'b0};
    wire [15:0] data_in;
    wire [23:1] bus_address;
    wire [15:0] bus_write_data;
    wire bus_rd,bus_hwr,bus_lwr;
    wire [15:0] bus_read_data = {bus_address,1'b0} < 24'h002000 ? memory[bus_address[12:1]] : 16'hffff;
    // A real peripheral-style ECLK wait, on the handler's mailbox write,
    // plus recurring DMA ownership windows exercise legitimate bridge waits.
    wire peripheral_wait = byte_address == 24'h001006;
    reg [6:0] dma_phase = 0;
    always @(posedge clk_sys) dma_phase <= dma_phase + 1'b1;
    wire dma_request = dma_phase[6:4] == 3'd1;
    integer peripheral_waits=0,dma_waits=0;
    always @(posedge clk_sys) begin
        if (reset_n && !as_n && dtack_n && peripheral_wait) peripheral_waits=peripheral_waits+1;
        if (reset_n && !as_n && dtack_n && dma_request) dma_waits=dma_waits+1;
    end
    minimig_m68k_bridge bridge(.clk(clk_sys),.clk7_en(clk7_en),.clk7n_en(clk7n_en),
        .c1(c1),.c3(c3),.eclk(eclk),.cck(cck),
        .vpa(peripheral_wait),.dbr(dma_request),.dbs(1'b1),.xbs(1'b0),.nrdy(1'b0),.bls(),.blit_nasty(1'b0),
        .memory_config(4'd0),._as(as_n),._lds(lds_n),._uds(uds_n),.r_w(rw),.cpu_long(1'b0),
        .long_en(),._dtack(dtack_n),.rd(bus_rd),.hwr(bus_hwr),.lwr(bus_lwr),
        .address(address),.address_out(bus_address),.data(data_in),
        .cpudatain(data_out),.data_out(bus_write_data),.data_in(bus_read_data),.rd_cyc(),
        ._cpu_reset(reset_n),.cpu_halt(1'b0),.host_cs(1'b0),.host_adr(23'd0),
        .host_we(1'b0),.host_bs(2'b00),.host_wdat(16'd0),.host_rdat(),.host_ack());

    classic_nuked_adapter dut (
        .clk_fast(clk_fast), .clk_7(clk_7), .clk_7_next(clk_7_next),
        .reset_n(reset_n), .dtack_n(dtack_n), .ipl_n(ipl_n),
        .data_in(data_in), .address(address), .data_out(data_out),
        .as_n(as_n), .uds_n(uds_n), .lds_n(lds_n), .rw(rw),
        .reset_out_n(reset_out_n), .fc(fc), .e_clk(e_clk), .halt_n(halt_n)
    );

    integer p, i;
    task emit(input [15:0] word_value);
        begin
            memory[p] = word_value;
            p = p + 1;
        end
    endtask

    initial begin
        for (i = 0; i < 4096; i = i + 1) memory[i] = 16'h4e71;
        memory[0] = 16'h0000; memory[1] = 16'h2000; // initial SSP
        memory[2] = 16'h0000; memory[3] = 16'h0100; // initial PC
        memory['h34] = 16'h0000; memory['h35] = 16'h0180; // level 2
        p = 'h80;
        // MOVE.W #$a55a,$1000
        emit('h33fc); emit('ha55a); emit('h0000); emit('h1000);
        // MOVE.B #$5a,$1003; MOVE.B #$a5,$1002
        emit('h13fc); emit('h005a); emit('h0000); emit('h1003);
        emit('h13fc); emit('h00a5); emit('h0000); emit('h1002);
        // TAS $1003 tests separate read/write strobes within a bus cycle.
        emit('h4af9); emit('h0000); emit('h1003);
        // MOVE.W $1002,D0; MOVE.W D0,$1004
        emit('h3039); emit('h0000); emit('h1002);
        emit('h33c0); emit('h0000); emit('h1004);
        // RESET must pulse the external reset pin and continue execution.
        emit('h4e70);
        emit('h33fc); emit('h1234); emit('h0000); emit('h1008);
        // Enable level 2, then STOP until the test bench requests it.
        emit('h46fc); emit('h2000);
        emit('h4e72); emit('h2000);
        emit('h33fc); emit('hc0de); emit('h0000); emit('h100a);
        emit('h60fe);
        p = 'hc0;
        // Interrupt handler: MOVE.W #$beef,$1006; RTE
        emit('h33fc); emit('hbeef); emit('h0000); emit('h1006);
        emit('h4e73);
        memory['h800] = 0; memory['h801] = 0; memory['h802] = 0;
        memory['h803] = 0; memory['h804] = 0; memory['h805] = 0;

        repeat (2048) @(negedge clk_fast);
        reset_n = 1;
    end

    reg transaction = 0;
    reg [23:1] held_address;
    reg [15:0] held_data;
    reg held_rw, held_uds, held_lds;
    integer transactions = 0;
    integer reads = 0, writes = 0, iacks = 0;
    reg iack_seen = 0;
    wire transfer = !as_n && (!uds_n || !lds_n);

    reg ack_seen=0;
    // Real bridge acknowledges and latches its data in its own chipset phase.
    always @(negedge clk_fast) begin
        if (!reset_n || !transfer || fc == 3'b111) begin
            transaction=0;ack_seen=0;
        end else if (!transaction) begin
            transaction=1;
            held_address=address;held_data=data_out;
            held_rw=rw;held_uds=uds_n;held_lds=lds_n;
        end else if (!dtack_n && !ack_seen) begin
            ack_seen=1;
            if (byte_address >= 24'h002000)
                $fatal(1,"PHASE=%0d unexpected memory access %06x FC=%x, vectors/ROM read wrong",phase_mode,byte_address,fc);
            transactions=transactions+1;
            if (rw) reads=reads+1;
            else writes=writes+1;
        end
        if (reset_n && !as_n && fc == 3'b111) begin
            if (!iack_seen) iacks=iacks+1;
            iack_seen=1;
        end else iack_seen=0;
    end
    // Writes also use the actual bridge strobes and registered CPU data.
    always @(posedge clk_sys) begin
        if (reset_n && bus_hwr) memory[bus_address[12:1]][15:8] <= bus_write_data[15:8];
        if (reset_n && bus_lwr) memory[bus_address[12:1]][7:0] <= bus_write_data[7:0];
    end

    integer software_resets = 0;
    always @(negedge reset_out_n)
        if (reset_n) software_resets = software_resets + 1;

    initial begin
        wait (reset_n);
        wait (memory['h804] == 16'h1234);
        // Let STOP execute, so the interrupt also proves STOP wakeup.
        repeat (4096) @(negedge clk_fast);
        ipl_n = 3'b101;
        wait (memory['h803] == 16'hbeef);
        ipl_n = 3'b111;
        wait (memory['h805] == 16'hc0de);
        if (memory['h800] !== 16'ha55a) $fatal(1, "word write failed");
        if (memory['h801] !== 16'ha5da) $fatal(1, "byte/TAS write failed");
        if (memory['h802] !== 16'ha5da) $fatal(1, "word read-back failed");
        if (software_resets != 1) $fatal(1, "RESET pulse count %0d", software_resets);
        if (iacks != 1) $fatal(1, "autovector acknowledge count %0d", iacks);
        if (peripheral_waits == 0 || dma_waits == 0)
            $fatal(1,"peripheral/DMA waits were not exercised");
        $display("PASS Nuked plus real Amiga bridge (phase %0d): reset fetch, byte/word, TAS, DMA/peripheral waits, RESET, STOP/IRQ/RTE (%0d reads, %0d writes)", phase_mode, reads, writes);
        $finish;
    end

    initial begin
        repeat (500000) @(negedge clk_fast);
        $fatal(1, "timeout: addr=%06x AS=%b DTACK=%b FC=%b RST=%b HALT=%b words=%04x/%04x/%04x/%04x/%04x/%04x",
            byte_address, as_n, dtack_n, fc, reset_out_n, halt_n,
            memory['h800], memory['h801], memory['h802], memory['h803], memory['h804], memory['h805]);
    end
endmodule
