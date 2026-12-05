// SPDX-License-Identifier: GPL-3.0-or-later
// Runtime USER-port selection for native Amiga controls and LLAPI 2P.
module classic_controllers #(
    parameter integer SETTLE_CYCLES = 7500 // 150 us at 50 MHz
) (
    input wire clk50,
    input wire clk_sys,
    input wire reset,
    input wire vblank,
    input wire osd_active,
    input wire [1:0] mode, // 0 USB, 1 LLAPI 2P, 2 Amiga joystick, 3 Amiga mouse
    input wire joy_swap,
    input wire [6:0] user_in,
    output wire [6:0] user_out,
    input wire [15:0] usbjoy0,
    input wire [15:0] usbjoy1,
    input wire [2:0] usbmousebuttons,
    output reg [15:0] joy0,
    output reg [15:0] joy1,
    output reg [2:0] mousebuttons,
    output wire osd_request
);
    localparam integer SC_W = $clog2(SETTLE_CYCLES + 1);

    // Both protocol direction changes and multi-bit mode CDC settle while
    // USER is released. Every changed synchronized request restarts the guard.
    (* async_reg="true" *) reg [1:0] mode_meta = 0, mode_sync = 0;
    (* async_reg="true" *) reg reset_meta = 1, reset_sync = 1;
    (* async_reg="true" *) reg [6:0] user50_meta = 7'h7f, user50_sync = 7'h7f;
    (* async_reg="true" *) reg vblank_meta = 0, vblank_sync = 0;
    reg [1:0] pending_mode = 0, active_mode50 = 0;
    reg [SC_W-1:0] fence_count = SETTLE_CYCLES;
    reg ready50 = 0;
    always @(posedge clk50) begin
        mode_meta <= mode;
        mode_sync <= mode_meta;
        reset_meta <= reset;
        reset_sync <= reset_meta;
        user50_meta <= user_in;
        user50_sync <= user50_meta;
        vblank_meta <= vblank;
        vblank_sync <= vblank_meta;
        if (reset_sync || mode_sync != pending_mode) begin
            pending_mode <= mode_sync;
            fence_count <= SETTLE_CYCLES;
            ready50 <= 0;
        end else if (fence_count != 0) begin
            fence_count <= fence_count - 1'b1;
            ready50 <= 0;
        end else begin
            active_mode50 <= pending_mode;
            ready50 <= 1;
        end
    end

    (* async_reg="true" *) reg [2:0] mode_flags_meta = 0, mode_flags_sync = 0;
    (* async_reg="true" *) reg [6:0] native_meta = 7'h7f, native_sync = 7'h7f;
    always @(posedge clk_sys) begin
        if (reset) begin
            mode_flags_meta <= 0;
            mode_flags_sync <= 0;
            native_meta <= 7'h7f;
            native_sync <= 7'h7f;
        end else begin
            mode_flags_meta <= {ready50,active_mode50};
            mode_flags_sync <= mode_flags_meta;
            native_meta <= user_in;
            native_sync <= native_meta;
        end
    end
    // A changed request inhibits the old mapping immediately in clk_sys;
    // the new mapping waits for the physical port's completed guard interval.
    wire ready_sys = mode_flags_sync[2] && mode_flags_sync[1:0] == mode;
    wire llapi_active50 = ready50 && active_mode50 == 1;
    wire llapi_active_sys = ready_sys && mode == 1;
    wire [15:0] llapi_joy0, llapi_joy1;
    wire [6:0] llapi_user_out;
    wire llapi_osd_request;

    amiga_serial #(.MODE(1),.SETTLE_CYCLES(SETTLE_CYCLES)) llapi_bridge (
        .clk50(clk50), .clk_sys(clk_sys),
        .reset(reset || !llapi_active_sys), .vblank(vblank_sync),
        // Existing amiga_serial passes OSD inhibit to LLAPI's ENABLE. This
        // also clears old decoded state while another USER mode is selected.
        .osd_active(osd_active || !llapi_active_sys),
        .user_in(llapi_active50 ? user50_sync : 7'h7f),
        .user_out(llapi_user_out),
        .usb1(usbjoy0), .usb2(usbjoy1),
        .joy1(llapi_joy0), .joy2(llapi_joy1),
        .osd_request(llapi_osd_request)
    );

    // All native Amiga lines are inputs. Ones release the MiSTer USER pins.
    assign user_out = llapi_active50 ? llapi_user_out : 7'h7f;
    assign osd_request = llapi_active_sys && llapi_osd_request;
    wire guest_inhibit = osd_active || osd_request;

    // Official native Amiga DB9 mapping. The spare USER4 line stays released.
    wire [15:0] native_joy = {10'd0,~native_sync[6],~native_sync[2],
                             ~native_sync[1],~native_sync[0],
                             ~native_sync[5],~native_sync[3]};
    wire [2:0] native_mouse_buttons = {1'b0,~native_sync[6],~native_sync[2]};
    reg [3:0] held_mouse_phase = 0;
    always @(posedge clk_sys) begin
        if (reset) held_mouse_phase <= 0;
        else if (ready_sys && mode == 3 && !guest_inhibit)
            held_mouse_phase <= native_joy[3:0];
    end
    wire [3:0] mouse_phase = guest_inhibit ? held_mouse_phase : native_joy[3:0];

    always @* begin
        joy0 = guest_inhibit ? 16'd0 : usbjoy0;
        joy1 = guest_inhibit ? 16'd0 : usbjoy1;
        mousebuttons = guest_inhibit ? 3'd0 : usbmousebuttons;
        if (ready_sys) begin
            case (mode)
                1: begin
                    joy0 = guest_inhibit ? 16'd0 : llapi_joy0;
                    joy1 = guest_inhibit ? 16'd0 : llapi_joy1;
                end
                2: begin
                    joy0 = guest_inhibit ? 16'd0 : native_joy;
                    joy1 = guest_inhibit ? 16'd0 : usbjoy0;
                end
                3: begin
                    // userio performs its own swap. Place quadrature on the
                    // logical input that reaches physical Amiga port 0.
                    // Keep fire bits clear, so a mouse click cannot select
                    // userio's automatic joystick mode.
                    if (joy_swap) begin
                        joy0 = {12'd0,mouse_phase};
                        joy1 = guest_inhibit ? 16'd0 : usbjoy0;
                    end else begin
                        joy0 = guest_inhibit ? 16'd0 : usbjoy0;
                        joy1 = {12'd0,mouse_phase};
                    end
                    mousebuttons = guest_inhibit ? 3'd0 :
                                   usbmousebuttons | native_mouse_buttons;
                end
                default: ;
            endcase
        end
    end

`ifndef SYNTHESIS
    initial if (SETTLE_CYCLES < 1)
        $fatal(1, "USER port guard must have a positive duration");
`endif
endmodule
