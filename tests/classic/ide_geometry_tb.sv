// SPDX-License-Identifier: GPL-3.0-or-later
`timescale 1ns/1ps
module ide_geometry_tb;
    reg clk = 0;
    always #5 clk = ~clk;
    reg [1:0] load = 0;
    reg [31:0] sectors [2];
    wire [15:0] cylinders [2];
    wire [1:0] ready;
    genvar bank;
    generate for (bank = 0; bank < 2; bank = bank + 1) begin : devices
        classic_ide_cylinders dut (
            .clk(clk), .load(load[bank]), .sectors(sectors[bank]),
            .cylinders(cylinders[bank]), .ready(ready[bank])
        );
    end endgenerate

    // Independent arithmetic reference; no shift/subtract implementation is
    // reproduced here. This division is testbench-only.
    function automatic [15:0] reference(input [31:0] value);
        reg [31:0] q;
        begin
            q = value / 32'd1008;
            if (q > 65535) reference = 16'hffff;
            else if (!q && value) reference = 1;
            else reference = q[15:0];
        end
    endfunction

    integer left [2];
    reg [15:0] expected [2];
    integer n;
    // A replacement load restarts the public 32-clock completion contract.
    // Check both banks on every clock, including overlapped/repeated mounts.
    always @(posedge clk) begin
        for (n = 0; n < 2; n = n + 1) begin
            if (load[n]) begin left[n] = 32; expected[n] = reference(sectors[n]); end
            else if (left[n]) left[n] = left[n] - 1;
        end
        #1;
        for (n = 0; n < 2; n = n + 1) begin
            if (ready[n] !== (left[n] == 0 && !load[n]))
                $fatal(1,"geometry completion timing bank=%0d remaining=%0d",n,left[n]);
            if (!left[n] && cylinders[n] !== expected[n])
                $fatal(1,"geometry value bank=%0d got=%0d expected=%0d",n,cylinders[n],expected[n]);
        end
    end

    integer cases = 0;
    task calculate(input [31:0] value);
        begin
            @(negedge clk); sectors[0] = value; load[0] = 1;
            #1; if (ready[0]) $fatal(1,"ready did not fall during mount");
            @(negedge clk); load[0] = 0;
            repeat (32) @(negedge clk);
            if (!ready[0] || cylinders[0] !== reference(value))
                $fatal(1,"division sectors=%0d got=%0d expected=%0d",value,cylinders[0],reference(value));
            cases = cases + 1;
        end
    endtask

    integer q, r, phase;
    reg [31:0] random_value = 32'h8f0135ad;
    initial begin
        for (n = 0; n < 2; n = n + 1) begin
            sectors[n] = 0; left[n] = 0; expected[n] = 0;
        end
        calculate(0); calculate(1);
        // Every unsaturated quotient boundary, plus the saturation boundary.
        for (q = 1; q <= 65536; q = q + 1) begin
            calculate(q * 1008 - 1);
            calculate(q * 1008);
            calculate(q * 1008 + 1);
        end
        // Every possible remainder at small and near-limit quotients.
        for (r = 0; r < 1008; r = r + 1) begin
            calculate(r);
            calculate(32767 * 1008 + r);
            calculate(65535 * 1008 + r);
        end
        calculate(32'h0fffffff); calculate(32'h10000000);
        calculate(32'hffffffff);
        for (q = 0; q < 256; q = q + 1) begin
            random_value = {random_value[30:0],random_value[31]^random_value[21]^random_value[1]^random_value[0]};
            calculate(random_value);
        end

        // Supersede work at every phase, including the final division edge.
        for (phase = 0; phase <= 32; phase = phase + 1) begin
            @(negedge clk); sectors[0] = 32'h10000000; load[0] = 1;
            @(negedge clk); load[0] = 0;
            repeat (phase) @(negedge clk);
            sectors[0] = (phase + 2) * 1008; load[0] = 1;
            #1; if (ready[0]) $fatal(1,"stale ready during remount phase=%0d",phase);
            @(negedge clk); load[0] = 0;
            repeat (32) @(negedge clk);
            if (cylinders[0] !== phase + 2) $fatal(1,"superseded result escaped");
        end
        // Both banks run independently; hold one mount high while replacing
        // its metadata, without delaying completion of the other bank.
        @(negedge clk); sectors[0] = 100800; sectors[1] = 201600; load = 3;
        @(negedge clk); load = 0;
        repeat (8) @(negedge clk);
        sectors[0] = 3024; load[0] = 1;
        @(negedge clk); sectors[0] = 4032;
        @(negedge clk); sectors[0] = 5040;
        @(negedge clk); load[0] = 0;
        repeat (32) @(negedge clk);
        if (ready !== 3 || cylinders[0] !== 5 || cylinders[1] !== 200)
            $fatal(1,"independent/held mounts failed");
        $display("PASS IDE geometry: %0d arithmetic cases, all quotient boundaries, remainder sweep, saturation, 33 remount phases and independent banks",cases);
        $finish;
    end
    initial #1000000000 $fatal(1,"geometry test timeout");
endmodule
