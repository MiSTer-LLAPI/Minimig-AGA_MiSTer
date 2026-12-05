// SPDX-License-Identifier: GPL-3.0-or-later
`timescale 1ns/1ps
// End-to-end test through the real Paula floppy controller and its FIFO.
module floppy_paula_tb;
    reg clk = 0;
    always #5 clk = ~clk;
    reg [1:0] div = 0;
    always @(posedge clk) div <= div + 1'd1;
    wire clk7_en = div == 0;
    reg reset = 1;
    reg [3:0] img_mounted = 0;
    wire [31:0] sd_lba [4];
    wire [3:0] sd_rd, sd_wr;
    reg [3:0] sd_ack = 0;
    reg [8:0] sd_buff_addr = 0;
    reg [7:0] sd_buff_dout = 0;
    reg sd_buff_wr = 0;
    wire [7:0] sd_buff_din [4];
    wire bus_req, io_fpga, io_strobe, io_wait;
    wire [15:0] io_din, io_dout;
    wire [3:0] error;
    classic_adf #(.POLL_CYCLES(4)) bridge (
        .clk(clk), .reset(reset), .img_mounted(img_mounted), .img_readonly(1'b0), .img_size(64'd901120),
        .sd_lba(sd_lba), .sd_rd(sd_rd), .sd_wr(sd_wr), .sd_ack(sd_ack),
        .sd_buff_addr(sd_buff_addr), .sd_buff_dout(sd_buff_dout), .sd_buff_wr(sd_buff_wr), .sd_buff_din(sd_buff_din),
        .bus_req(bus_req), .bus_grant(bus_req), .io_fpga(io_fpga), .io_strobe(io_strobe),
        .io_din(io_din), .io_dout(io_dout), .io_wait(io_wait), .error(error)
    );
    reg [7:0] program_reg = 0;
    reg [15:0] program_data = 0;
    reg drain = 0, feed = 0;
    reg [1:0] dma_phase = 0;
    reg dma_read_cycle = 0, dma_write_cycle = 0;
    wire dmal, dmas, blckint;
    wire [15:0] paula_data;
    reg [7:0] fixture [0:511];
    reg [15:0] expected [0:543], write_fixture [0:543];
    integer read_words = 0, written_words = 0, blocks_written = 0;
    // Agnus grants disk slots, not a transfer on every 7 MHz edge. Leave time
    // for the original FIFO's registered empty/data outputs between slots.
    always @(posedge clk) if (clk7_en) dma_phase <= dma_phase + 1'd1;
    always @(negedge clk) begin
        dma_read_cycle <= drain && div == 0 && dma_phase == 0 && dmal && !dmas;
        dma_write_cycle <= feed && div == 0 && dma_phase == 0 && dmal && dmas;
    end
    wire [7:0] reg_address = dma_read_cycle ? 8'h04 : dma_write_cycle ? 8'h13 : program_reg;
    wire [15:0] bus_data = feed ? write_fixture[written_words < 544 ? written_words : 543] : program_data;
    paula_floppy paula (
        .clk(clk), .clk7_en(clk7_en), .clk7n_en(div == 2), .reset(reset), .ntsc(1'b0), .sof(1'b0), .enable(1'b1),
        .reg_address_in(reg_address), .data_in(bus_data), .data_out(paula_data), .dmal(dmal), .dmas(dmas),
        ._step(1'b1), .direc(1'b0), ._sel(4'b1110), .side(1'b1), ._motor(1'b0), .blckint(blckint), .wordsync(1'b1),
        .IO_ENA(io_fpga), .IO_STROBE(io_strobe), .IO_WAIT(io_wait), .IO_DIN(io_din), .IO_DOUT(io_dout),
        .floppy_drives(2'd3), .floppy_zero_active(1'b0), .floppy_ext_drive(12'd0), .floppy_speed_allowed(1'b0),
        .enable_mister_floppy(1'b0), .precomp(2'd0), .USER_IN(7'h7f)
    );
    always @(posedge clk) begin
        if (clk7_en && dma_read_cycle) begin
            #1;
            if (read_words >= 541 || paula_data !== expected[read_words + 3])
                $fatal(1,"Paula DMA read word %0d got %h expected %h",read_words,paula_data,expected[read_words+3]);
            read_words = read_words + 1;
        end
        if (clk7_en && dma_write_cycle) written_words <= written_words + 1;
    end
    integer sd_state = 0, sd_index = 0;
    always @(posedge clk) begin
        sd_buff_wr <= 0;
        case (sd_state)
            0: if (sd_rd[0]) begin
                if (sd_lba[0] !== 66) $fatal(1,"Paula read wrong LBA");
                sd_ack <= 1; sd_index <= 0; sd_state <= 1;
            end else if (sd_wr[0]) begin
                if (sd_lba[0] !== 69) $fatal(1,"Paula write wrong LBA");
                sd_ack <= 1; sd_index <= 0; sd_state <= 3;
            end
            1: begin
                sd_buff_wr <= 1; sd_buff_addr <= sd_index; sd_buff_dout <= fixture[sd_index];
                if (sd_index == 511) sd_state <= 2;
                else sd_index <= sd_index + 1;
            end
            2: begin sd_ack <= 0; sd_state <= 0; end
            3: begin sd_buff_addr <= sd_index; sd_state <= 4; end
            4: sd_state <= 5;
            5: begin
                if (sd_buff_din[0] !== fixture[sd_index]) $fatal(1,"Paula write byte %0d mismatch",sd_index);
                if (sd_index == 511) begin sd_ack <= 0; sd_state <= 0; blocks_written <= blocks_written + 1; end
                else begin sd_index <= sd_index + 1; sd_state <= 3; end
            end
        endcase
    end
    task tick;
        @(posedge clk); #2;
    endtask
    task register_write(input [7:0] address, input [15:0] value);
        @(negedge clk);
        while (div != 0) @(negedge clk);
        program_reg = address; program_data = value;
        tick(); @(negedge clk); program_reg = 0;
        repeat (8) tick();
    endtask
    string dir;
    initial begin
        if (!$value$plusargs("VECTORS=%s",dir)) $fatal(1,"VECTORS required");
        $readmemh({dir,"/floppy_data.hex"}, fixture);
        $readmemh({dir,"/floppy_mfm_6_0.hex"}, expected);
        $readmemh({dir,"/floppy_mfm_6_3.hex"}, write_fixture);
        // Select cylinder 3 for this test; the synthesised original drive
        // counters use FPGA power-up state and are not initialised in simulation.
        paula.dsktrack[0] = 3;
        paula.step_ena_cnt = 0;
        repeat (24) tick();
        @(negedge clk); reset = 0; img_mounted = 1;
        tick(); @(negedge clk); img_mounted = 0;
        repeat (80) tick();
        register_write(8'h12,16'h821d); // DSKLEN, 541 words after word sync
        register_write(8'h12,16'h821d);
        drain = 1;
        wait (read_words == 541);
        wait (blckint);
        @(negedge clk); drain = 0;
        repeat (40) tick();
        register_write(8'h12,16'hc220); // DMA a complete sector back to ADF
        register_write(8'h12,16'hc220);
        feed = 1;
        wait (written_words == 544);
        @(negedge clk); feed = 0;
        wait (blocks_written == 1);
        repeat (40) tick();
        if (error !== 0) $fatal(1,"Paula bridge diagnostics %h",error);
        $display("PASS Classic ADF with real Paula: register-started DMA, word sync, FIFO read/write, completed ADF sector");
        $finish;
    end
    initial #10000000 $fatal(1,"timeout read=%0d write=%0d state=%0d",read_words,written_words,bridge.state);
endmodule
