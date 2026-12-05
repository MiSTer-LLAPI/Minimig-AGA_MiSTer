// SPDX-License-Identifier: GPL-3.0-or-later
`timescale 1ns/1ps
module input_bridge_tb;
    reg clk = 0;
    always #5 clk = !clk;
    reg reset = 1;
    reg [10:0] ps2_key = 0;
    reg [24:0] ps2_mouse = 0;
    reg [15:0] ps2_mouse_ext = 0;
    wire [7:0] event_data;
    wire [1:0] event_type;
    wire event_level;
    wire [2:0] mouse_buttons;
    wire caps_lock, reset_combo, queue_overflow;

    classic_input_bridge #(.KEY_PERIOD_CYCLES(64)) dut (
        .clk(clk), .reset(reset), .ps2_key(ps2_key),
        .ps2_mouse(ps2_mouse), .ps2_mouse_ext(ps2_mouse_ext),
        .kbd_mouse_data(event_data), .kbd_mouse_type(event_type),
        .kbd_mouse_level(event_level), .mouse_buttons(mouse_buttons),
        .caps_lock(caps_lock), .reset_combo(reset_combo),
        .queue_overflow(queue_overflow)
    );

    // Exercise the real CIA sampling path, not only the adapter's output.
    reg [1:0] cia_div = 0;
    always @(posedge clk) cia_div <= cia_div + 1'b1;
    wire [7:0] cia_sdr;
    ciaa cia (
        .clk(clk), .clk7_en(cia_div == 0), .clk7n_en(cia_div == 2),
        .aen(1'b1), .rd(1'b1), .wr(1'b0), .reset(reset),
        .rs(4'hc), .data_in(8'd0), .data_out(cia_sdr),
        .tick(1'b0), .eclk(1'b0), .cnt_in(1'b1), .irq(),
        .porta_in(6'b111111), .porta_out(), .portb_in(8'hff),
        .kms_level(event_level), .kbd_mouse_type(event_type),
        .kbd_mouse_data(event_data), .freeze(), .hrtmon_en(1'b0)
    );

    reg [7:0] expected_keys [0:255];
    integer expected_write = 0, expected_read = 0;
    integer clocks = 0, last_event = -1000, last_key = -1000;
    integer mouse_x_total = 0, mouse_y_total = 0;
    integer expected_x_total = 0, expected_y_total = 0;
    integer mouse_events = 0;
    integer cia_check_cycle = -1;
    reg [7:0] expected_cia_sdr;
    reg old_level = 0;
    reg pair_pending = 0;
    reg [9:0] old_payload = 0;

    always @(posedge clk) begin
        #1;
        if (reset) begin
            old_level = event_level;
            old_payload = {event_type,event_data};
        end else begin
            clocks = clocks + 1;
            if (clocks == cia_check_cycle && cia_sdr !== expected_cia_sdr)
                $fatal(1, "CIA missed key capture: expected SDR %02x, got %02x",
                       expected_cia_sdr, cia_sdr);
            if (event_level != old_level) begin
                if (clocks - last_event < 8)
                    $fatal(1, "event payload changed before CIA capture window");
                last_event = clocks;
                case (event_type)
                    2: begin
                        if (pair_pending) $fatal(1, "key interrupted an X/Y pair");
                        if (clocks - last_key < 64) $fatal(1, "keyboard pacing violated");
                        last_key = clocks;
                        if (expected_read >= expected_write)
                            $fatal(1, "unexpected key %02x", event_data);
                        if (event_data !== expected_keys[expected_read])
                            $fatal(1, "key %0d: expected %02x, got %02x", expected_read,
                                   expected_keys[expected_read],event_data);
                        expected_read = expected_read + 1;
                        expected_cia_sdr = ~{event_data[6:0],event_data[7]};
                        cia_check_cycle = clocks + 6;
                    end
                    0: begin
                        if (pair_pending) $fatal(1, "mouse X without previous Y");
                        pair_pending = 1;
                        mouse_x_total = mouse_x_total + $signed(event_data);
                        mouse_events = mouse_events + 1;
                    end
                    1: begin
                        if (!pair_pending) $fatal(1, "unpaired Y or unintended wheel event");
                        pair_pending = 0;
                        mouse_y_total = mouse_y_total + $signed(event_data);
                        mouse_events = mouse_events + 1;
                    end
                    default: $fatal(1, "unexpected OSD key event in native bridge");
                endcase
            end else if ({event_type,event_data} !== old_payload)
                $fatal(1, "event data changed without its toggle");
            old_level = event_level;
            old_payload = {event_type,event_data};
        end
    end

    task automatic key(input [8:0] scan, input pressed, input integer expected);
        begin
            @(negedge clk);
            if (expected >= 0) begin
                expected_keys[expected_write] = expected[7:0];
                expected_write = expected_write + 1;
            end
            ps2_key = {!ps2_key[10],pressed,scan};
            @(negedge clk);
        end
    endtask

    task automatic tap(input [8:0] scan, input [7:0] expected);
        begin
            key(scan,1,expected);
            key(scan,0,expected | 8'h80);
        end
    endtask

    function automatic integer clipped(input integer value);
        begin
            if (value > 127) clipped = 127;
            else if (value < -127) clipped = -127;
            else clipped = value;
        end
    endfunction

    task automatic mouse(input integer dx, input integer ps2_dy,
                         input [2:0] buttons, input [7:0] wheel);
        reg [7:0] flags;
        begin
            @(negedge clk);
            expected_x_total = expected_x_total + clipped(dx);
            expected_y_total = expected_y_total + clipped(-ps2_dy);
            flags = 8'h08 | {5'd0,buttons};
            if (dx < 0) flags = flags | 8'h10;
            if (ps2_dy < 0) flags = flags | 8'h20;
            ps2_mouse = {!ps2_mouse[24],ps2_dy[7:0],dx[7:0],flags};
            ps2_mouse_ext = {8'hff,wheel};
            @(negedge clk);
            if (mouse_buttons !== buttons) $fatal(1, "mouse button mapping");
        end
    endtask

    task automatic drain;
        integer limit;
        begin
            limit = 0;
            while ((expected_read != expected_write || pair_pending ||
                    mouse_x_total != expected_x_total || mouse_y_total != expected_y_total) &&
                   limit < 20000) begin
                @(negedge clk);
                limit = limit + 1;
            end
            if (limit == 20000) $fatal(1, "lost queued input event");
            repeat (16) @(negedge clk);
            if (queue_overflow) $fatal(1, "unexpected input queue overflow");
        end
    endtask

    integer i, saved_events;
    initial begin
        repeat (8) @(negedge clk);
        reset = 0;
        tap(9'h01c,8'h20); // A
        tap(9'h01a,8'h31); // Z
        tap(9'h00e,8'h00); // Grave has key code zero, not an unmapped key.
        tap(9'h012,8'h60); // Left Shift
        tap(9'h059,8'h61); // Right Shift
        tap(9'h014,8'h63); // Left Control
        tap(9'h114,8'h63); // Right Control
        tap(9'h011,8'h64); // Left Alt
        tap(9'h111,8'h65); // Right Alt
        tap(9'h175,8'h4c); // Extended Up
        tap(9'h075,8'h3e); // Keypad 8 is distinct from extended Up.
        tap(9'h15a,8'h43); // Keypad Enter
        tap(9'h05a,8'h44); // Main Return
        tap(9'h078,8'h5f); // F11 maps to Help.
        key(9'h007,1,-1); // F12 belongs to the host OSD.
        key(9'h007,0,-1);
        key(9'h177,1,-1); // Pause has no native Amiga key.
        key(9'h177,0,-1);

        // Packets overlap queued keyboard traffic. Test the PS/2 sign bit
        // separately from byte bit 7, and reverse PS/2 Y into Amiga direction.
        mouse(10,-5,3'b001,8'h7f);
        mouse(-7,6,3'b010,8'h80);
        mouse(200,-200,3'b101,0);
        mouse(-255,255,3'b000,0);
        for (i=0;i<6;i=i+1) mouse(100,-80,3'b011,8'h01);
        drain();
        $display("PASS: native key mapping, make/break order, queue, pacing, real CIA capture and concurrent mouse input");

        key(9'h058,1,8'h62);
        if (!caps_lock) $fatal(1, "Caps Lock did not latch on");
        key(9'h058,1,-1); // Host repeat must not toggle Caps Lock.
        key(9'h058,0,-1);
        key(9'h058,1,8'he2);
        if (caps_lock) $fatal(1, "Caps Lock did not latch off");
        key(9'h058,0,-1);
        key(9'h01c,1,8'h20);
        key(9'h01c,1,-1); // Repeated raw make does not create guest repeats.
        key(9'h01c,0,8'ha0);
        drain();
        $display("PASS: Caps Lock latch and duplicate-make suppression");

        // Two PC Control keys represent one native Amiga Control key.
        key(9'h014,1,8'h63);
        key(9'h114,1,-1);
        key(9'h014,0,-1);
        key(9'h114,0,8'he3);
        drain();

        key(9'h014,1,8'h63);
        key(9'h11f,1,8'h66);
        if (reset_combo) $fatal(1, "incomplete reset chord activated");
        key(9'h127,1,8'h67);
        if (!reset_combo) $fatal(1, "Ctrl + both Amiga keys did not activate");
        key(9'h127,0,8'he7);
        if (reset_combo) $fatal(1, "reset chord did not release");
        key(9'h11f,0,8'he6);
        key(9'h014,0,8'he3);
        drain();

        saved_events = mouse_events;
        mouse(0,0,3'b100,8'h7f); // Native mouse: ignore wheel and extra buttons.
        repeat (32) @(negedge clk);
        if (mouse_events != saved_events) $fatal(1, "wheel extension reached native mouse");
        if (mouse_buttons !== 3'b100) $fatal(1, "third native mouse button lost");
        $display("PASS: native mouse buttons, Y polarity, 9-bit input saturation, movement accumulation and reset chord");
        $finish;
    end
    initial begin
        #1000000;
        $fatal(1, "input bridge timeout");
    end
endmodule
