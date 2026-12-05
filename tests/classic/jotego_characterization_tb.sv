// SPDX-License-Identifier: GPL-3.0-or-later
// Characterization of the pinned JTFRAME phase generator, not Amiga validation.
`timescale 1ns/1ps

module jotego_characterization_tb;
    reg clk = 0;
    always #5 clk = ~clk;

    reg rst = 1;
    reg as_n = 1;
    reg [1:0] ds_n = 2'b11;
    reg rnw = 1;
    reg bus_cs = 0;
    reg bus_busy = 0;
    reg bus_legit = 1;
    reg bus_ack = 0;
    reg bgack_n = 1;
    reg [1:0] waitn = 0;
    wire phi1, phi2, dtack_n;
    wire nominal_phi1, nominal_phi2;

    jtframe_68kdtack_cen #(.MFREQ(28375)) dut (
        .rst(rst), .clk(clk), .cpu_cen(phi1), .cpu_cenb(phi2),
        .bus_cs(bus_cs), .bus_busy(bus_busy), .bus_legit(bus_legit),
        .bus_ack(bus_ack), .RnW(rnw), .BGACKn(bgack_n),
        .ASn(as_n), .DSn(ds_n), .num(4'd1), .den(5'd4),
        .waitn(waitn), .DTACKn(dtack_n), .fave(), .fworst()
    );

    // At nominal 68000 speed, one CPU clock occupies four 28 MHz clocks.
    // This independent reference never suppresses phases for memory latency.
    reg [1:0] ref_div = 0;
    always @(posedge clk) begin
        if (rst) ref_div <= 0;
        else ref_div <= ref_div + 1'b1;
    end
    assign nominal_phi2 = !rst && ref_div == 2;
    assign nominal_phi1 = !rst && ref_div == 0;

    integer emitted = 0;
    integer nominal = 0;
    integer phase_mismatches = 0;
    integer extra_phases = 0;
    reg check_nominal = 0;
    reg observe_boundary = 0;
    reg seen_phase = 0;
    reg last_phi1 = 0;
    reg ref_started = 0;

    // The accumulator starts its first Phi2 after two master clocks. In the
    // initial counter-zero slot there has not yet been a full CPU clock.
    wire ref_phi1 = nominal_phi1 && ref_started;
    always @(posedge clk) begin
        if (rst) begin
            emitted = 0;
            nominal = 0;
            phase_mismatches = 0;
            extra_phases = 0;
            seen_phase = 0;
            last_phi1 = 0;
            ref_started = 0;
        end else begin
            if (nominal_phi2) ref_started = 1;
            if (phi1 && phi2) $fatal(1, "both CPU phases asserted");
            if (phi1 || phi2) begin
                if (seen_phase && last_phi1 == phi1)
                    $fatal(1, "CPU phases stopped alternating");
                seen_phase = 1;
                last_phi1 = phi1;
                emitted = emitted + 1;
            end
            if (ref_phi1 || nominal_phi2) nominal = nominal + 1;
            if (check_nominal &&
                ({phi1,phi2} !== {ref_phi1,nominal_phi2}))
                $fatal(1, "legitimate wait changed nominal CPU phases");
            if (observe_boundary) begin
                if ((ref_phi1 || nominal_phi2) &&
                    ({phi1,phi2} !== {ref_phi1,nominal_phi2}))
                    phase_mismatches = phase_mismatches + 1;
                if ((phi1 || phi2) && !(ref_phi1 || nominal_phi2))
                    extra_phases = extra_phases + 1;
            end
        end
    end

    task automatic reset_case;
        begin
            @(negedge clk);
            rst = 1;
            as_n = 1;
            ds_n = 2'b11;
            rnw = 1;
            bus_cs = 0;
            bus_busy = 0;
            bus_legit = 1;
            bus_ack = 0;
            bgack_n = 1;
            waitn = 0;
            check_nominal = 0;
            observe_boundary = 0;
            repeat (4) @(negedge clk);
            rst = 0;
        end
    endtask

    task automatic consume_phase(input want_phi1);
        begin
            @(negedge clk);
            while (!(want_phi1 ? phi1 : phi2)) @(negedge clk);
            @(posedge clk);
            #1;
        end
    endtask

    // Emulate a read's AS/data-strobe transition immediately after the Phi1
    // that enters S2. Memory stays busy until the scenario explicitly releases it.
    task automatic start_read(input legitimate);
        begin
            bus_legit = legitimate;
            bus_cs = 1;
            bus_busy = 1;
            @(negedge clk);
            while (!phi1) @(negedge clk);
            @(posedge clk);
            #1;
            as_n = 0;
            ds_n = 0;
        end
    endtask

    integer held_emitted;
    integer debt;
    initial begin
        reset_case();
        check_nominal = 1;
        start_read(1);
        repeat (40) begin
            @(negedge clk);
            if (!dtack_n) $fatal(1, "busy real device acknowledged early");
        end
        if (emitted != nominal) $fatal(1, "real wait lost CPU clocks");
        bus_busy = 0;
        repeat (4) @(negedge clk);
        if (dtack_n) $fatal(1, "ready real device not acknowledged");
        $display("PASS: legitimate device/DMA waits retain every nominal phase");

        reset_case();
        start_read(0);
        repeat (20) @(negedge clk);
        held_emitted = emitted;
        repeat (10) @(negedge clk);
        if (emitted != held_emitted)
            $fatal(1, "artificial busy RAM did not hold DTACK-sampling phase");
        debt = nominal - emitted;
        if (debt <= 0) $fatal(1, "artificial wait generated no withheld phases");
        bus_busy = 0;
        repeat (100) @(negedge clk);
        if (dtack_n) $fatal(1, "ready artificial RAM not acknowledged");
        if (emitted != nominal) $fatal(1, "withheld phases were not repaid exactly");
        $display("PASS: artificial latency holds phases and repays %0d withheld events", debt);

        // A counterexample to connecting bus_legit=!ramsel directly. End an
        // artificial RAM read on Phi1 after its S4/S6/S7 completion sequence.
        // bus_legit prevents catch-up but cannot restore chipset phase while
        // an odd number of half-cycle events is still owed.
        reset_case();
        start_read(0);
        repeat (31) @(negedge clk);
        bus_busy = 0;
        while (dtack_n || !phi2) @(negedge clk);
        @(posedge clk);
        #1;                       // DTACK sampled on Phi2 in S4.
        consume_phase(1);         // Enter S6.
        consume_phase(0);         // Enter S7, data captured by the CPU.
        consume_phase(1);         // Complete this read and release strobes.
        as_n = 1;
        ds_n = 2'b11;
        bus_cs = 0;
        bus_legit = 1;
        debt = nominal - emitted;
        if (debt <= 0 || !(debt & 1))
            $fatal(1, "could not arrange odd debt at a valid transfer boundary: %0d", debt);
        observe_boundary = 1;
        repeat (20) begin
            @(negedge clk);
        end
        if (extra_phases != 0) $fatal(1, "recovery leaked into legitimate wait");
        if (phase_mismatches == 0)
            $fatal(1, "expected phase-boundary counterexample no longer reproduced");
        if (nominal - emitted != debt)
            $fatal(1, "legitimate interval charged/recovered artificial debt");
        $display("OBSERVED_UNRESOLVED: %0d nominal slots have inverted Phi1/Phi2 after a transfer with %0d phases still owed", phase_mismatches, debt);
        $display("PASS: characterization completed; Amiga integration remains gated on phase alignment");
        $finish;
    end

    initial begin
        #100000;
        $fatal(1, "characterization timeout");
    end
endmodule
