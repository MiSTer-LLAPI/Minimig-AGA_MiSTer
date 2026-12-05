// SPDX-License-Identifier: GPL-3.0-or-later
`timescale 1ns/1ps
module quadrature_tb;
    reg clk = 0, clk50 = 0;
    // Independent 50 MHz USER clock and approximately 28.57 MHz system clock.
    always #17.5 clk = !clk;
    always #10 clk50 = !clk50;
    reg [1:0] clk7_div = 0;
    always @(posedge clk) clk7_div <= clk7_div + 1'b1;
    wire clk7_en = clk7_div == 0;

    reg reset = 1;
    reg swap = 0;
    reg [6:0] user_in = 7'h7f;
    reg [2:0] usb_mouse_buttons = 0;
    wire [15:0] joy0,joy1;
    wire [2:0] mouse_buttons;
    wire [6:0] user_out;
    classic_controllers controls (
        .clk50(clk50),.clk_sys(clk),.reset(reset),.vblank(1'b0),
        .osd_active(1'b0),.mode(2'd3),.joy_swap(swap),
        .user_in(user_in),.user_out(user_out),
        .usbjoy0(16'd0),.usbjoy1(16'd0),.usbmousebuttons(usb_mouse_buttons),
        .joy0(joy0),.joy1(joy1),.mousebuttons(mouse_buttons),.osd_request()
    );

    reg [7:0] reg_address = 8'h05; // JOY0DAT byte address 00A.
    reg [15:0] write_data = 0;
    wire [15:0] read_data;
    wire fire0_n,fire1_n;
    reg io_ena = 0,io_strobe = 0;
    reg [15:0] io_data = 0;
    userio dut (
        .clk(clk),.reset(reset),.clk7_en(clk7_en),
        .reg_address_in(reg_address),.data_in(write_data),.data_out(read_data),
        .pot_cnt_en(1'b0),._fire0(fire0_n),._fire1(fire1_n),
        ._fire0_dat(1'b1),._fire1_dat(1'b1),
        ._joy1(~joy0),._joy2(~joy1),.joy_ana1(16'd0),.joy_ana2(16'd0),
        .mouse_btn(mouse_buttons),.kms_level(1'b0),
        .kbd_mouse_type(2'd0),.kbd_mouse_data(8'd0),.aud_mix(),
        .IO_ENA(io_ena),.IO_STROBE(io_strobe),.IO_WAIT(),.IO_DIN(io_data),
        .memory_config(),.chipset_config(),.floppy_config(),.floppy_ext_drive(),
        .user_port_mode(),.scanline(),.ar(),.blver(),.ide_config(),
        .cpu_config(),.cache_config(),.bootrom(),.usrrst(),.cpurst(),.cpuhlt(),
        .host_cs(),.host_adr(),.host_we(),.host_bs(),.host_wdat(),
        .host_rdat(16'd0),.host_ack(1'b0)
    );

    integer expected_x = 0, expected_y = 0;
    integer transitions = 0;
    reg [3:0] current_quad = 0;

    task automatic configure_swap(input enabled);
        begin
            @(negedge clk);
            swap = enabled;
            io_ena = 1; io_strobe = 1; io_data = 16'h00f9;
            @(negedge clk); io_strobe = 0;
            @(negedge clk); io_strobe = 1; io_data = enabled ? 16'h0008 : 16'h0000;
            @(negedge clk); io_strobe = 0;
            @(negedge clk); io_ena = 0;
            repeat (20) @(negedge clk);
            if (dut.joy_swap !== enabled) $fatal(1,"userio joystick config not applied");
        end
    endtask

    task automatic set_quad(input [3:0] phase);
        begin
            // These are physical pin changes, deliberately not clock-aligned.
            current_quad = phase;
            user_in[3] = !phase[0];
            user_in[5] = !phase[1];
            user_in[0] = !phase[2];
            user_in[1] = !phase[3];
        end
    endtask

    task automatic check_position;
        begin
            reg_address = 8'h05;
            #1;
            if (read_data !== {expected_y[7:0],expected_x[7:0]})
                $fatal(1,"lost/extra quadrature edge (swap=%b edge=%0d): expected %02x%02x, got %04x",
                       swap,transitions,expected_y[7:0],expected_x[7:0],read_data);
            if (dut.joy1enable !== 1'b0)
                $fatal(1,"native mouse selected automatic joystick mode");
            if (user_out !== 7'h7f) $fatal(1,"passive native mouse drove USER");
        end
    endtask

    task automatic step(input [3:0] phase,input integer dx,input integer dy);
        begin
            set_quad(phase);
            expected_x = expected_x + dx;
            expected_y = expected_y + dy;
            transitions = transitions + 1;
            // 703 ns moves the next transition across the 35/140 ns phases;
            // it also allows the CDC and two 7 MHz history stages to settle.
            #703;
            check_position();
        end
    endtask

    task automatic clear_position;
        begin
            set_quad(0);
            #1000;
            @(negedge clk);
            reg_address = 8'h1b; // JOYTEST (036).
            write_data = 0;
            repeat (20) @(negedge clk);
            reg_address = 8'h05;
            expected_x = 0;
            expected_y = 0;
            repeat (20) @(negedge clk);
            check_position();
        end
    endtask

    integer setting,offset,cycle;
    initial begin
        repeat (12) @(negedge clk);
        configure_swap(0);
        reset = 0;
        while (!controls.ready_sys) @(negedge clk);

        for (setting=0;setting<2;setting=setting+1) begin
            configure_swap(setting[0]);
            clear_position();
            // Sweep initial phase offsets. The transitions thereafter also
            // drift relative to both the 28 MHz clock and 7 MHz enable.
            for (offset=0;offset<8;offset=offset+1) begin
                #(1 + offset*19);
                for (cycle=0;cycle<2;cycle=cycle+1) begin
                    step(4, 1,0); step(5, 1,0); step(1, 1,0); step(0, 1,0);
                    step(8, 0,1); step(10,0,1); step(2, 0,1); step(0, 0,1);
                end
                step(1,-1,0); step(5,-1,0); step(4,-1,0); step(0,-1,0);
                step(2,0,-1); step(10,0,-1); step(8,0,-1); step(0,0,-1);
            end
            $display("PASS: userio real JOY0DAT counts X/Y forward/reverse at asynchronous phases, swap=%0d",setting);

            // Fire lines must enter the mouse inputs, never the joystick
            // fire bits that switch userio into joystick mode.
            user_in[2] = 0;
            #1000;
            if (fire0_n !== 0 || fire1_n !== 1) $fatal(1,"native left mouse button/CIA fire");
            check_position();
            user_in[2] = 1;
            user_in[6] = 0;
            #1000;
            reg_address = 8'h0b; // POTINP (016).
            #1;
            if (read_data[10] !== 0 || fire0_n !== 1) $fatal(1,"native right mouse button/POTINP");
            check_position();
            user_in[6] = 1;
            usb_mouse_buttons = 3'b100;
            #1000;
            reg_address = 8'h0b;
            #1;
            if (read_data[8] !== 0) $fatal(1,"USB middle mouse button not preserved");
            check_position();
            usb_mouse_buttons = 0;
            #1000;
            if (fire0_n !== 1) $fatal(1,"mouse release");
        end
        $display("PASS: %0d quadrature transitions and native/USB buttons without automatic joystick selection",transitions);
        $finish;
    end
    initial begin
        #2000000;
        $fatal(1,"quadrature integration timeout");
    end
endmodule
