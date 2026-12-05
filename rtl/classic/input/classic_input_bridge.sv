// SPDX-License-Identifier: GPL-3.0-or-later
// Generic MiSTer hps_io input events to the Minimig CIA/userio event interface.
// Key positions follow Main_MiSTer's ev2ps2 / ev2amiga tables; see README.md.
module classic_input_bridge #(
    // Use an upper bound covering both PAL and NTSC clocks for >= 10 ms.
    parameter integer CLK_HZ = 29000000,
    parameter integer KEY_PERIOD_CYCLES = (CLK_HZ + 99) / 100,
    parameter integer EVENT_GAP_CYCLES = 8,
    parameter integer KEY_FIFO_DEPTH = 32
) (
    input wire clk,
    input wire reset,
    input wire [10:0] ps2_key,
    input wire [24:0] ps2_mouse,
    input wire [15:0] ps2_mouse_ext,
    output reg [7:0] kbd_mouse_data,
    output reg [1:0] kbd_mouse_type,
    output reg kbd_mouse_level,
    output reg [2:0] mouse_buttons,
    output reg caps_lock,
    output wire reset_combo,
    output reg queue_overflow
);
    localparam integer KP_W = $clog2(KEY_FIFO_DEPTH);
    localparam integer KT_W = $clog2(KEY_PERIOD_CYCLES + 1);
    localparam integer EG_W = $clog2(EVENT_GAP_CYCLES + 1);

    // Bit 7 is clear for a valid seven-bit Amiga key position; FF is unmapped.
    function automatic [7:0] amiga_position(input [8:0] key);
        begin
            case (key)
                9'h076: amiga_position = 8'h45; // Escape
                9'h016: amiga_position = 8'h01; // 1
                9'h01e: amiga_position = 8'h02;
                9'h026: amiga_position = 8'h03;
                9'h025: amiga_position = 8'h04;
                9'h02e: amiga_position = 8'h05;
                9'h036: amiga_position = 8'h06;
                9'h03d: amiga_position = 8'h07;
                9'h03e: amiga_position = 8'h08;
                9'h046: amiga_position = 8'h09;
                9'h045: amiga_position = 8'h0a; // 0
                9'h04e: amiga_position = 8'h0b; // Minus
                9'h055: amiga_position = 8'h0c; // Equals
                9'h066: amiga_position = 8'h41; // Backspace
                9'h00d: amiga_position = 8'h42; // Tab
                9'h015: amiga_position = 8'h10; // Q
                9'h01d: amiga_position = 8'h11;
                9'h024: amiga_position = 8'h12;
                9'h02d: amiga_position = 8'h13;
                9'h02c: amiga_position = 8'h14;
                9'h035: amiga_position = 8'h15;
                9'h03c: amiga_position = 8'h16;
                9'h043: amiga_position = 8'h17;
                9'h044: amiga_position = 8'h18;
                9'h04d: amiga_position = 8'h19; // P
                9'h054: amiga_position = 8'h1a; // Left bracket
                9'h05b: amiga_position = 8'h1b; // Right bracket
                9'h05a: amiga_position = 8'h44; // Return
                9'h014, 9'h114: amiga_position = 8'h63; // Control
                9'h01c: amiga_position = 8'h20; // A
                9'h01b: amiga_position = 8'h21;
                9'h023: amiga_position = 8'h22;
                9'h02b: amiga_position = 8'h23;
                9'h034: amiga_position = 8'h24;
                9'h033: amiga_position = 8'h25;
                9'h03b: amiga_position = 8'h26;
                9'h042: amiga_position = 8'h27;
                9'h04b: amiga_position = 8'h28; // L
                9'h04c: amiga_position = 8'h29; // Semicolon
                9'h052: amiga_position = 8'h2a; // Quote
                9'h00e: amiga_position = 8'h00; // Grave
                9'h012: amiga_position = 8'h60; // Left Shift
                9'h05d, 9'h170: amiga_position = 8'h0d; // Backslash / Insert
                9'h01a: amiga_position = 8'h31; // Z
                9'h022: amiga_position = 8'h32;
                9'h021: amiga_position = 8'h33;
                9'h02a: amiga_position = 8'h34;
                9'h032: amiga_position = 8'h35;
                9'h031: amiga_position = 8'h36;
                9'h03a: amiga_position = 8'h37; // M
                9'h041: amiga_position = 8'h38; // Comma
                9'h049: amiga_position = 8'h39; // Period
                9'h04a: amiga_position = 8'h3a; // Slash
                9'h059: amiga_position = 8'h61; // Right Shift
                9'h07c: amiga_position = 8'h5d; // Keypad multiply
                9'h011: amiga_position = 8'h64; // Left Alt
                9'h029: amiga_position = 8'h40; // Space
                9'h058: amiga_position = 8'h62; // Caps Lock
                9'h005: amiga_position = 8'h50; // F1
                9'h006: amiga_position = 8'h51;
                9'h004: amiga_position = 8'h52;
                9'h00c: amiga_position = 8'h53;
                9'h003: amiga_position = 8'h54;
                9'h00b: amiga_position = 8'h55;
                9'h083: amiga_position = 8'h56;
                9'h00a: amiga_position = 8'h57;
                9'h001: amiga_position = 8'h58;
                9'h009: amiga_position = 8'h59; // F10
                9'h06c: amiga_position = 8'h3d; // Keypad 7
                9'h075: amiga_position = 8'h3e;
                9'h07d: amiga_position = 8'h3f;
                9'h07b: amiga_position = 8'h4a; // Keypad minus
                9'h06b: amiga_position = 8'h2d;
                9'h073: amiga_position = 8'h2e;
                9'h074: amiga_position = 8'h2f;
                9'h079: amiga_position = 8'h5e; // Keypad plus
                9'h069: amiga_position = 8'h1d;
                9'h072: amiga_position = 8'h1e;
                9'h07a: amiga_position = 8'h1f;
                9'h070: amiga_position = 8'h0f; // Keypad 0
                9'h071: amiga_position = 8'h3c; // Keypad decimal
                9'h061: amiga_position = 8'h30; // ISO extra key
                9'h078: amiga_position = 8'h5f; // F11 -> Help
                9'h15a: amiga_position = 8'h43; // Keypad Enter
                9'h14a: amiga_position = 8'h5c; // Keypad divide
                9'h111: amiga_position = 8'h65; // Right Alt
                9'h175: amiga_position = 8'h4c; // Up
                9'h17d: amiga_position = 8'h5b; // Page Up -> keypad )
                9'h16b: amiga_position = 8'h4f; // Left
                9'h174: amiga_position = 8'h4e; // Right
                9'h172: amiga_position = 8'h4d; // Down
                9'h17a: amiga_position = 8'h5a; // Page Down -> keypad (
                9'h171: amiga_position = 8'h46; // Delete
                9'h11f: amiga_position = 8'h66; // Left GUI -> Left Amiga
                9'h127: amiga_position = 8'h67; // Right GUI -> Right Amiga
                default: amiga_position = 8'hff;
            endcase
        end
    endfunction

    function automatic signed [7:0] clip_delta(input signed [16:0] value);
        begin
            if (value > 17'sd127) clip_delta = 8'sd127;
            else if (value < -17'sd127) clip_delta = -8'sd127;
            else clip_delta = value[7:0];
        end
    endfunction

    reg key_seen, mouse_seen;
    reg [511:0] key_down;
    reg [7:0] key_fifo [0:KEY_FIFO_DEPTH-1];
    reg [KP_W-1:0] key_write, key_read;
    reg [KP_W:0] key_count;
    reg [KT_W-1:0] key_timer;
    reg [EG_W-1:0] event_gap;

    wire key_event = key_seen != ps2_key[10];
    wire [8:0] key_index = ps2_key[8:0];
    wire key_pressed = ps2_key[9];
    wire [7:0] key_position = amiga_position(key_index);
    wire key_is_caps = key_position == 8'h62;
    wire key_changed = key_down[key_index] != key_pressed;
    wire other_control_down = key_index[8] ? key_down[9'h014] : key_down[9'h114];
    // Caps Lock latches on each physical press. Repeats and its physical
    // release do not generate a second Amiga event.
    wire key_valid = key_event && !key_position[7] && key_changed &&
                     (!key_is_caps || key_pressed) &&
                     (key_position != 8'h63 || !other_control_down);
    wire [7:0] key_code = {key_is_caps ? caps_lock : !key_pressed,
                           key_position[6:0]};

    reg signed [16:0] mouse_x, mouse_y;
    reg mouse_y_pending;
    reg [7:0] saved_y;
    wire mouse_event = mouse_seen != ps2_mouse[24];
    wire signed [8:0] packet_x = {ps2_mouse[4], ps2_mouse[15:8]};
    wire signed [8:0] packet_y = {ps2_mouse[5], ps2_mouse[23:16]};
    wire signed [7:0] incoming_x = clip_delta({{8{packet_x[8]}}, packet_x});
    wire signed [7:0] incoming_y = clip_delta(-$signed({{8{packet_y[8]}}, packet_y}));
    wire signed [7:0] mouse_step_x = clip_delta(mouse_x);
    wire signed [7:0] mouse_step_y = clip_delta(mouse_y);

    // Finish each X/Y pair before considering a key. The paired X always
    // resets userio's legacy wheel discriminator before the following Y.
    wire emit_y = event_gap == 0 && mouse_y_pending;
    wire emit_key = event_gap == 0 && !mouse_y_pending &&
                    key_timer == 0 && key_count != 0;
    wire emit_x = event_gap == 0 && !mouse_y_pending && !emit_key &&
                  (mouse_x != 0 || mouse_y != 0);
    wire push_key = key_valid && (key_count < KEY_FIFO_DEPTH || emit_key);

    assign reset_combo = (key_down[9'h014] || key_down[9'h114]) &&
                         key_down[9'h11f] && key_down[9'h127];

    always @(posedge clk) begin
        if (reset) begin
            key_seen <= ps2_key[10];
            mouse_seen <= ps2_mouse[24];
            key_down <= 0;
            key_write <= 0;
            key_read <= 0;
            key_count <= 0;
            key_timer <= 0;
            event_gap <= 0;
            mouse_x <= 0;
            mouse_y <= 0;
            mouse_y_pending <= 0;
            saved_y <= 0;
            mouse_buttons <= 0;
            kbd_mouse_data <= 0;
            kbd_mouse_type <= 0;
            kbd_mouse_level <= 0;
            caps_lock <= 0;
            queue_overflow <= 0;
        end else begin
            key_seen <= ps2_key[10];
            mouse_seen <= ps2_mouse[24];
            if (key_timer != 0) key_timer <= key_timer - 1'b1;
            if (event_gap != 0) event_gap <= event_gap - 1'b1;
            if (key_event) key_down[key_index] <= key_pressed;

            if (push_key) begin
                key_fifo[key_write] <= key_code;
                key_write <= key_write + 1'b1;
                if (key_is_caps) caps_lock <= !caps_lock;
            end else if (key_valid) queue_overflow <= 1;
            if (emit_key) key_read <= key_read + 1'b1;
            case ({push_key, emit_key})
                2'b10: key_count <= key_count + 1'b1;
                2'b01: key_count <= key_count - 1'b1;
                default: ;
            endcase

            // Account for simultaneous new USB packets and a drained pair.
            mouse_x <= mouse_x + (mouse_event ? $signed(incoming_x) : 17'sd0) -
                       (emit_x ? $signed(mouse_step_x) : 17'sd0);
            mouse_y <= mouse_y + (mouse_event ? $signed(incoming_y) : 17'sd0) -
                       (emit_x ? $signed(mouse_step_y) : 17'sd0);
            if (mouse_event) mouse_buttons <= ps2_mouse[2:0];

            if (emit_key || emit_x || emit_y) begin
                kbd_mouse_level <= !kbd_mouse_level;
                event_gap <= EVENT_GAP_CYCLES - 1;
                if (emit_key) begin
                    kbd_mouse_type <= 2;
                    kbd_mouse_data <= key_fifo[key_read];
                    key_timer <= KEY_PERIOD_CYCLES - 1;
                end else if (emit_x) begin
                    kbd_mouse_type <= 0;
                    kbd_mouse_data <= mouse_step_x;
                    saved_y <= mouse_step_y;
                    mouse_y_pending <= 1;
                end else begin
                    kbd_mouse_type <= 1;
                    kbd_mouse_data <= saved_y;
                    mouse_y_pending <= 0;
                end
            end
        end
    end

    // Native A500/Plus/A600 mice expose buttons and two axes. The generic
    // interface's wheel and extra-button extension is intentionally unused.
    wire unused_mouse_extensions = ^ps2_mouse_ext;

`ifndef SYNTHESIS
    initial begin
        if (KEY_FIFO_DEPTH < 2 || (KEY_FIFO_DEPTH & (KEY_FIFO_DEPTH-1)) != 0)
            $fatal(1, "KEY_FIFO_DEPTH must be a power of two >= 2");
        if (EVENT_GAP_CYCLES < 8 || KEY_PERIOD_CYCLES < EVENT_GAP_CYCLES)
            $fatal(1, "input event pacing is too short for the CIA interface");
    end
`endif
endmodule
