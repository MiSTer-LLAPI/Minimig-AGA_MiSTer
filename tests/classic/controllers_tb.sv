// SPDX-License-Identifier: GPL-3.0-or-later
`timescale 1ns/1ps
module controllers_tb;
    reg clk50 = 0, clk_sys = 0;
    always #10 clk50 = !clk50;
    always #17 clk_sys = !clk_sys;
    reg reset = 1, osd_active = 0, joy_swap = 0;
    reg [1:0] mode = 0;
    reg [6:0] user_in = 7'h7f;
    wire [6:0] user_out;
    reg [15:0] usbjoy0 = 16'h0111, usbjoy1 = 16'h0222;
    reg [2:0] usbmousebuttons = 3'b100;
    wire [15:0] joy0,joy1;
    wire [2:0] mousebuttons;
    wire osd_request;

    classic_controllers dut (
        .clk50(clk50),.clk_sys(clk_sys),.reset(reset),
        .vblank(1'b0),.osd_active(osd_active),.mode(mode),.joy_swap(joy_swap),
        .user_in(user_in),.user_out(user_out),
        .usbjoy0(usbjoy0),.usbjoy1(usbjoy1),.usbmousebuttons(usbmousebuttons),
        .joy0(joy0),.joy1(joy1),.mousebuttons(mousebuttons),.osd_request(osd_request)
    );

    reg [31:0] llapi_b0 = 32'h01000001, llapi_b1 = 32'h02000002;
    reg llapi_e0 = 1, llapi_e1 = 1;
    reg [6:0] llapi_pins = 0;
    wire [15:0] physical_mouse = joy_swap ? joy0 : joy1;
    wire [15:0] physical_game = joy_swap ? joy1 : joy0;

    // The existing protocol engine is tested separately. Inject decoded
    // packets and a deliberately active driver to stress selection/isolation.
    initial begin
        force dut.llapi_bridge.llapi.b1 = llapi_b0;
        force dut.llapi_bridge.llapi.b2 = llapi_b1;
        force dut.llapi_bridge.llapi.t1 = 8'd27;
        force dut.llapi_bridge.llapi.t2 = 8'd27;
        force dut.llapi_bridge.llapi.e1 = llapi_e0;
        force dut.llapi_bridge.llapi.e2 = llapi_e1;
        force dut.llapi_bridge.drive = llapi_pins;
    end

    always @(negedge clk50) begin
        if (!dut.llapi_active50 && user_out !== 7'h7f)
            $fatal(1,"inactive protocol drove the USER port");
        if (dut.fence_count != 0 && user_out !== 7'h7f)
            $fatal(1,"USER port was not released throughout mode guard");
    end

    task automatic settle_sys;
        begin repeat (12) @(negedge clk_sys); end
    endtask

    task automatic select_mode(input [1:0] selection);
        time changed_at;
        integer limit;
        begin
            @(negedge clk_sys);
            mode = selection;
            changed_at = $time;
            #1;
            limit = 0;
            while (!dut.ready_sys && limit < 20000) begin
                @(negedge clk50);
                limit = limit + 1;
            end
            if (limit == 20000) $fatal(1,"mode failed to arm");
            if ($time-changed_at < 150000)
                $fatal(1,"mode armed before 150 us release interval");
            settle_sys();
        end
    endtask

    task automatic native_state(input [3:0] quad,input [1:0] buttons);
        begin
            @(negedge clk_sys);
            user_in = 7'h7f;
            user_in[3] = !quad[0];
            user_in[5] = !quad[1];
            user_in[0] = !quad[2];
            user_in[1] = !quad[3];
            user_in[2] = !buttons[0];
            user_in[6] = !buttons[1];
            settle_sys();
        end
    endtask

    task automatic check_mouse(input [3:0] quad,input [2:0] buttons);
        begin
            if (physical_mouse !== {12'd0,quad})
                $fatal(1,"quadrature or fire bits wrong after swap=%b: %04x",joy_swap,physical_mouse);
            if (physical_game !== usbjoy0) $fatal(1,"other USB pad lost in native mouse mode");
            if (mousebuttons !== buttons) $fatal(1,"native/USB mouse button merge");
            if (user_out !== 7'h7f) $fatal(1,"native mouse drove USER");
        end
    endtask

    integer i;
    reg [15:0] expected;
    time final_change;
    initial begin
        repeat (8) @(negedge clk_sys);
        reset = 0;
        settle_sys();
        if (joy0 !== usbjoy0 || joy1 !== usbjoy1 || mousebuttons !== usbmousebuttons)
            $fatal(1,"USB fallback during startup guard");
        while (!dut.ready_sys) @(negedge clk_sys);

        select_mode(2);
        for (i=0;i<7;i=i+1) begin
            user_in = 7'h7f ^ (7'b1 << i);
            expected = 0;
            case(i)
                3: expected = 16'h01;
                5: expected = 16'h02;
                0: expected = 16'h04;
                1: expected = 16'h08;
                2: expected = 16'h10;
                6: expected = 16'h20;
            endcase
            settle_sys();
            if (joy0 !== expected || joy1 !== usbjoy0)
                $fatal(1,"native joystick USER%0d mapping: %h/%h",i,joy0,joy1);
            if (mousebuttons !== usbmousebuttons) $fatal(1,"USB mouse buttons lost");
        end
        osd_active = 1;
        settle_sys();
        if (joy0 || joy1 || mousebuttons) $fatal(1,"native joystick OSD inhibit");
        osd_active = 0;
        $display("PASS: native joystick pinout, two-stage input capture, USB fallback and OSD inhibit");

        native_state(0,0);
        select_mode(3);
        native_state(0,0); check_mouse(0,3'b100);
        native_state(1,1); check_mouse(1,3'b101);
        native_state(5,2); check_mouse(5,3'b110);
        native_state(4,3); check_mouse(4,3'b111);
        native_state(0,0); check_mouse(0,3'b100);
        joy_swap = 1;
        native_state(2,1); check_mouse(2,3'b101);
        native_state(10,2); check_mouse(10,3'b110);
        native_state(8,3); check_mouse(8,3'b111);
        native_state(0,0); check_mouse(0,3'b100);
        native_state(5,3); check_mouse(5,3'b111);
        osd_active = 1;
        native_state(10,0);
        if (physical_mouse !== 16'h5 || physical_game || mousebuttons)
            $fatal(1,"OSD must hold quadrature phase while releasing buttons");
        osd_active = 0;
        settle_sys();
        check_mouse(10,3'b100);
        $display("PASS: raw native mouse quadrature, fixed Amiga port, both swaps, button routing and OSD phase hold");

        select_mode(1);
        if (user_out !== 7'h00) $fatal(1,"LLAPI driver not selected after guard");
        if (joy0 !== 16'h11 || joy1 !== 16'h22) $fatal(1,"LLAPI decoded P1/P2 mapping");
        llapi_e1 = 0;
        settle_sys();
        if (joy0 !== 16'h11 || joy1 !== usbjoy0) $fatal(1,"single LLAPI fallback");
        llapi_e0 = 0;
        settle_sys();
        if (joy0 !== usbjoy0 || joy1 !== usbjoy1) $fatal(1,"LLAPI disconnect fallback");
        llapi_e0 = 1; llapi_e1 = 1;
        llapi_b0 = (1<<26)|(1<<5)|1;
        settle_sys();
        if (!osd_request || joy0 || joy1 || mousebuttons) $fatal(1,"LLAPI OSD chord");
        osd_active = 1; llapi_b0 = 1;
        settle_sys();
        if (joy0 || joy1 || mousebuttons) $fatal(1,"LLAPI active OSD inhibit");
        osd_active = 0;
        select_mode(0);
        if (user_out !== 7'h7f || joy0 !== usbjoy0 || joy1 !== usbjoy1 || osd_request)
            $fatal(1,"LLAPI state/driver leaked into USB mode");
        $display("PASS: LLAPI selection, decoded packets, disconnect fallback, menu chord and output isolation");

        // Change twice before a guard completes. An intermediate LLAPI mode
        // must never drive the port, and the final mode needs its own 150 us.
        mode = 1;
        repeat (100) @(negedge clk50);
        mode = 3;
        final_change = $time;
        #1;
        while (!dut.ready_sys) begin
            @(negedge clk50);
            if (user_out !== 7'h7f) $fatal(1,"transient LLAPI mode drove USER");
        end
        if ($time-final_change < 150000) $fatal(1,"changed mode did not restart guard");
        $display("PASS: 150 us mode guard and restart on rapid mode changes");

        select_mode(0);
        release dut.llapi_bridge.llapi.b1;
        release dut.llapi_bridge.llapi.b2;
        release dut.llapi_bridge.llapi.t1;
        release dut.llapi_bridge.llapi.t2;
        release dut.llapi_bridge.llapi.e1;
        release dut.llapi_bridge.llapi.e2;
        release dut.llapi_bridge.drive;
        settle_sys();
        if (dut.llapi_bridge.llapi.p1.ENABLE !== 1'b0 ||
            dut.llapi_bridge.llapi.p2.ENABLE !== 1'b0 ||
            dut.llapi_bridge.llapi.e1 !== 1'b0 ||
            dut.llapi_bridge.llapi.e2 !== 1'b0 ||
            dut.llapi_bridge.llapi.b1 !== 0 || dut.llapi_bridge.llapi.b2 !== 0)
            $fatal(1,"inactive LLAPI engine retained decoded controller state");
        $display("PASS: real LLAPI ENABLE inhibition clears stale decoded state when inactive");
        $finish;
    end
    initial begin
        #3000000;
        $fatal(1,"controller selector timeout");
    end
endmodule
