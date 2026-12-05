// SPDX-License-Identifier: GPL-3.0-or-later
`timescale 1ns/1ps
module floppy_codec_tb;
    reg clk = 0;
    always #5 clk = ~clk;
    reg reset = 1, load_clear = 0, load_wr = 0, host_read = 0;
    reg [8:0] load_addr = 0, host_addr = 0;
    reg [7:0] load_data = 0;
    wire [7:0] host_data;
    reg enc_start = 0, enc_take = 0, dec_reset = 0, dec_valid = 0;
    reg [15:0] dec_word = 0;
    reg [7:0] dec_track = 7;
    wire enc_valid, enc_last, enc_done, enc_last_bit, dec_ready, dec_commit, dec_error;
    wire [15:0] enc_word;
    wire [3:0] dec_sector;
    reg [7:0] fixture [0:511];
    reg [15:0] expected [0:893];
    string dir;
    integer commits = 0, errors = 0;
    classic_mfm_sector dut (
        .clk(clk), .reset(reset), .load_clear(load_clear), .load_wr(load_wr),
        .load_addr(load_addr), .load_data(load_data), .host_read(host_read), .host_addr(host_addr), .host_data(host_data),
        .enc_start(enc_start), .enc_track(8'd7), .enc_sector(4'd10), .enc_sync(16'h4489), .enc_previous_bit(1'b0),
        .enc_valid(enc_valid), .enc_word(enc_word), .enc_take(enc_take), .enc_last(enc_last), .enc_done(enc_done), .enc_last_bit(enc_last_bit),
        .dec_reset(dec_reset), .dec_track(dec_track), .dec_valid(dec_valid), .dec_word(dec_word), .dec_ready(dec_ready),
        .dec_commit(dec_commit), .dec_sector(dec_sector), .dec_error(dec_error)
    );
    always @(posedge clk) begin
        if (dec_commit) commits <= commits + 1;
        if (dec_error) errors <= errors + 1;
    end
    task tick;
        @(posedge clk); #1;
    endtask
    task decode(input integer corruption);
        @(negedge clk); dec_reset = 1; host_read = 0;
        tick();
        @(negedge clk); dec_reset = 0;
        for (integer n = 0; n < 544; n = n + 1) begin
            while (!dec_ready) tick();
            @(negedge clk); dec_valid = 1;
            dec_word = expected[n] ^ ((n == corruption) ? 16'h0001 : 16'h0000);
            tick();
            @(negedge clk); dec_valid = 0;
            tick();
        end
        repeat (3) tick();
    endtask
    initial begin
        if (!$value$plusargs("VECTORS=%s",dir)) $fatal(1,"VECTORS required");
        $readmemh({dir,"/floppy_data.hex"}, fixture);
        $readmemh({dir,"/floppy_mfm_7_10.hex"}, expected);
        repeat (3) tick();
        @(negedge clk); reset = 0; load_clear = 1;
        tick();
        @(negedge clk); load_clear = 0;
        for (integer n = 0; n < 512; n = n + 1) begin
            load_wr = 1; load_addr = n; load_data = fixture[n];
            tick(); @(negedge clk);
        end
        load_wr = 0; enc_start = 1;
        tick(); @(negedge clk); enc_start = 0;
        for (integer n = 0; n < 894; n = n + 1) begin
            while (!enc_valid) tick();
            if (enc_word !== expected[n]) $fatal(1,"encoded word %0d: got %h expected %h",n,enc_word,expected[n]);
            if (enc_last !== (n == 893)) $fatal(1,"sector/gap size");
            // Exercise ready/valid backpressure without allowing the word to advance.
            repeat (n % 3) begin tick(); if (enc_word !== expected[n]) $fatal(1,"unstable stalled MFM word"); end
            @(negedge clk); enc_take = 1;
            tick(); @(negedge clk); enc_take = 0;
        end
        repeat (3) tick();
        decode(-1);
        if (commits !== 1 || errors !== 0 || dec_sector !== 10) $fatal(1,"valid sector rejected");
        host_read = 1;
        for (integer n = 0; n < 512; n = n + 1) begin
            @(negedge clk); host_addr = n;
            tick();
            if (host_data !== fixture[n]) $fatal(1,"decoded byte %0d mismatch",n);
        end
        decode(543);
        if (commits !== 1 || errors < 1) $fatal(1,"bad data checksum accepted");
        decode(26);
        if (commits !== 1 || errors < 2) $fatal(1,"bad header checksum accepted");
        dec_track = 8;
        decode(-1);
        if (commits !== 1 || errors < 3) $fatal(1,"wrong track accepted");
        $display("PASS Classic MFM: independent vector, gap/clock bits, backpressure, decode, checksums, track validation");
        $finish;
    end
    initial #1000000 $fatal(1,"timeout");
endmodule
