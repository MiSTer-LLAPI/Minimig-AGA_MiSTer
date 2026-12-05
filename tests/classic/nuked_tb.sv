`timescale 1ns/1ps
// Self-contained ROM; no Commodore ROM or commercial test program is used.
module nuked_tb;
    reg clk_fast = 0;
    always #5 clk_fast = ~clk_fast;
    reg [3:0] divider = 0;
    wire [3:0] divider_next = divider + 4'd1;
    always @(posedge clk_fast) divider <= divider_next;
    wire clk_7 = divider[3];
    wire clk_7_next = divider_next[3];

    reg reset_n = 0;
    reg dtack_n = 1;
    reg [2:0] ipl_n = 3'b111;
    wire [23:1] address;
    wire [15:0] data_out;
    wire as_n, uds_n, lds_n, rw, reset_out_n, e_clk, halt_n;
    wire [2:0] fc;
    reg [15:0] memory [0:4095];
    wire [23:0] byte_address = {address, 1'b0};
    wire [15:0] data_in = (byte_address < 24'h002000)
                           ? memory[address[12:1]] : 16'hffff;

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
    integer remaining = 0;
    integer transactions = 0;
    integer reads = 0, writes = 0, iacks = 0;
    reg iack_seen = 0;
    wire transfer = !as_n && (!uds_n || !lds_n);

    // Inject different DTACK delays on successive transfers. Re-arm on the
    // data strobes, not AS alone: the TAS read/write sequence keeps AS low.
    always @(negedge clk_fast) begin
        if (!reset_n || !transfer || fc == 3'b111) begin
            dtack_n = 1;
            transaction = 0;
        end else if (!transaction) begin
            transaction = 1;
            held_address = address;
            held_data = data_out;
            held_rw = rw; held_uds = uds_n; held_lds = lds_n;
            remaining = 20 + 16 * (transactions % 5);
        end else if (dtack_n) begin
            if ({address, rw, uds_n, lds_n} !==
                {held_address, held_rw, held_uds, held_lds})
                $fatal(1, "bus control changed during DTACK wait");
            if (!rw && data_out !== held_data)
                $fatal(1, "write data changed during DTACK wait");
            if (remaining > 0) remaining = remaining - 1;
            else begin
                if (byte_address >= 24'h002000)
                    $fatal(1, "unexpected memory access %06x FC=%x", byte_address, fc);
                dtack_n = 0;
                transactions = transactions + 1;
                if (rw) reads = reads + 1;
                else begin
                    writes = writes + 1;
                    if (!uds_n) memory[address[12:1]][15:8] = data_out[15:8];
                    if (!lds_n) memory[address[12:1]][7:0] = data_out[7:0];
                end
            end
        end
        if (reset_n && !as_n && fc == 3'b111) begin
            if (!iack_seen) iacks = iacks + 1;
            iack_seen = 1;
        end else iack_seen = 0;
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
        $display("PASS Nuked: reset fetch, byte/word, TAS, DTACK waits, RESET, STOP/IRQ/RTE (%0d reads, %0d writes)", reads, writes);
        $finish;
    end

    initial begin
        repeat (500000) @(negedge clk_fast);
        $fatal(1, "timeout: addr=%06x AS=%b DTACK=%b FC=%b RST=%b HALT=%b words=%04x/%04x/%04x/%04x/%04x/%04x",
            byte_address, as_n, dtack_n, fc, reset_out_n, halt_n,
            memory['h800], memory['h801], memory['h802], memory['h803], memory['h804], memory['h805]);
    end
endmodule
