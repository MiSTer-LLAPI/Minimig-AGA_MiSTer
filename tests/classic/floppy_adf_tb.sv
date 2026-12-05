// SPDX-License-Identifier: GPL-3.0-or-later
`timescale 1ns/1ps
// Behavioral hosts exercise the actual ADF bridge and codec. They model the
// documented Paula word handshake/FIFO and generic MiSTer SD block protocol.
module floppy_adf_tb;
    reg clk = 0;
    always #5 clk = ~clk;
    reg reset = 1;
    reg [3:0] img_mounted = 0;
    reg img_readonly = 0;
    reg [63:0] img_size = 0;
    wire [31:0] sd_lba [4];
    wire [3:0] sd_rd, sd_wr;
    reg [3:0] sd_ack = 0;
    reg [8:0] sd_buff_addr = 0;
    reg [7:0] sd_buff_dout = 0;
    reg sd_buff_wr = 0;
    wire [7:0] sd_buff_din [4];
    wire bus_req, io_fpga, io_strobe;
    reg bus_grant = 0, io_wait = 0;
    wire [15:0] io_din;
    reg [15:0] io_dout = 0;
    wire [3:0] image_present, image_writable, error;
    classic_adf #(.POLL_CYCLES(4)) dut (.*);

    reg [7:0] fixture [0:511];
    reg [15:0] read_expected [0:543], write_fixture [0:543];
    string dir;
    integer fake_mode = 0; // 0 idle, 1 read, 2 write
    integer selected_drive = 0;
    integer read_words = 0, write_index = 0, corrupt_word = -1;
    integer sd_reads = 0, sd_writes = 0, sd_written_bytes = 0;
    integer grant_delay = 3;
    always @(posedge clk) begin
        if (!bus_req) begin bus_grant <= 0; grant_delay <= 3; end
        else if (!bus_grant) begin
            if (grant_delay == 0) bus_grant <= 1;
            else grant_delay <= grant_delay - 1;
        end
    end

    integer paula_word = 0, paula_delay = 0;
    reg paula_busy = 0;
    reg [15:0] accepted_word;
    integer fifo_available;
    always @(posedge clk) begin
        if (!io_fpga) begin
            io_wait <= 0;
            paula_word <= 0;
            paula_busy <= 0;
        end else begin
            if (io_strobe) begin
                if (paula_busy || io_wait) $fatal(1,"overlapping Paula transfers");
                accepted_word <= io_din;
                io_wait <= 1;
                paula_busy <= 1;
                paula_delay <= 2 + (paula_word % 3);
            end
            if (paula_busy) begin
                if (paula_delay != 0) paula_delay <= paula_delay - 1;
                else begin
                    io_wait <= 0;
                    paula_busy <= 0;
                    case (paula_word)
                        0: io_dout <= (selected_drive << 14) | 16'h3806 | ((fake_mode == 1) ? 16'h0100 : 0) | ((fake_mode == 2) ? 16'h0200 : 0);
                        1: io_dout <= 16'h4489;
                        2: begin
                            fifo_available = 544 - write_index;
                            if (fifo_available > 17) fifo_available = 17;
                            io_dout <= (fake_mode == 2) ? 16'h8000 | fifo_available : 16'h8440;
                        end
                        3: begin
                            if (fake_mode == 1) begin
                                if (read_words >= 544 || accepted_word !== read_expected[read_words])
                                    $fatal(1,"ADF read MFM mismatch at word %0d: %h",read_words,accepted_word);
                                read_words <= read_words + 1;
                                if (read_words == 543) fake_mode <= 0;
                                io_dout <= 16'h8000;
                            end else if (fake_mode == 2) begin
                                if (write_index >= 544) $fatal(1,"Paula write FIFO underflow");
                                io_dout <= write_fixture[write_index] ^ ((write_index == corrupt_word) ? 16'h0001 : 16'h0000);
                                write_index <= write_index + 1;
                                if (write_index == 543) fake_mode <= 0;
                            end else io_dout <= 0;
                        end
                    endcase
                    if (paula_word < 3) paula_word <= paula_word + 1;
                end
            end
        end
    end

    integer sd_state = 0, sd_drive = 0, sd_index = 0, sd_delay = 0;
    always @(posedge clk) begin
        sd_buff_wr <= 0;
        case (sd_state)
            0: if (sd_rd != 0 || sd_wr != 0) begin
                if ((sd_rd & (sd_rd - 1)) != 0 || (sd_wr & (sd_wr - 1)) != 0 || (sd_rd != 0 && sd_wr != 0))
                    $fatal(1,"multiple SD operations");
                for (integer n = 0; n < 4; n = n + 1) if (sd_rd[n] || sd_wr[n]) sd_drive = n;
                sd_index <= 0;
                sd_delay <= 2;
                sd_ack <= 4'b0001 << sd_drive;
                if (sd_rd != 0) begin
                    if (sd_drive != 0 || sd_lba[sd_drive] !== 32'd66) $fatal(1,"read LBA/drive mapping");
                    sd_reads <= sd_reads + 1;
                    sd_state <= 1;
                end else begin
                    if (sd_drive != 1 || sd_lba[sd_drive] !== 32'd69) $fatal(1,"write LBA/drive mapping");
                    sd_writes <= sd_writes + 1;
                    sd_state <= 3;
                end
            end
            1: if (sd_delay != 0) sd_delay <= sd_delay - 1;
               else begin
                    sd_buff_addr <= sd_index;
                    sd_buff_dout <= fixture[sd_index];
                    sd_buff_wr <= 1;
                    sd_delay <= sd_index % 3;
                    if (sd_index == 511) begin
                        // Deliberately deliver the final byte one clock after
                        // ACK falls, like the pipelined hps_io buffer strobe.
                        sd_ack <= 0;
                        sd_buff_wr <= 0;
                        sd_state <= 6;
                    end
                    else sd_index <= sd_index + 1;
               end
            2: begin sd_ack <= 0; sd_state <= 0; end
            3: begin sd_buff_addr <= sd_index; sd_state <= 4; end
            4: sd_state <= 5;
            5: begin
                if (sd_buff_din[sd_drive] !== fixture[sd_index]) $fatal(1,"ADF write byte %0d mismatch",sd_index);
                sd_written_bytes <= sd_written_bytes + 1;
                if (sd_index == 511) begin sd_ack <= 0; sd_state <= 0; end
                else begin sd_index <= sd_index + 1; sd_state <= 3; end
            end
            6: begin sd_buff_wr <= 1; sd_state <= 7; end
            7: sd_state <= 0;
        endcase
    end

    task tick;
        @(posedge clk); #1;
    endtask
    task mount(input [3:0] mask, input ro, input [63:0] size);
        @(negedge clk); img_mounted = mask; img_readonly = ro; img_size = size;
        tick();
        @(negedge clk); img_mounted = 0;
        repeat (3) tick();
    endtask
    task start_write(input integer corrupt);
        wait (!bus_req);
        @(negedge clk); selected_drive = 1; write_index = 0; corrupt_word = corrupt; fake_mode = 2;
    endtask
    initial begin
        if (!$value$plusargs("VECTORS=%s",dir)) $fatal(1,"VECTORS required");
        $readmemh({dir,"/floppy_data.hex"}, fixture);
        $readmemh({dir,"/floppy_mfm_6_0.hex"}, read_expected);
        $readmemh({dir,"/floppy_mfm_6_3.hex"}, write_fixture);
        repeat (4) tick();
        @(negedge clk); reset = 0;
        mount(4'b0011,0,64'd901120);
        @(negedge clk); fake_mode = 1;
        wait (read_words == 544);
        wait (!bus_req);
        if (sd_reads !== 1) $fatal(1,"read sector fetched more than once");
        start_write(-1);
        wait (sd_written_bytes == 512);
        repeat (30) tick();
        if (sd_writes !== 1 || error !== 0) $fatal(1,"valid write failed: diagnostics %h",error);
        // Read-only media is drained/validated but never sent to the SD writer.
        mount(4'b0010,1,64'd901120);
        start_write(-1);
        wait (write_index == 544);
        repeat (100) tick();
        if (sd_writes !== 1 || !error[2]) $fatal(1,"write protection bypassed");
        // A bad sector checksum cannot result in a partially written ADF block.
        mount(4'b0010,0,64'd901120);
        start_write(543);
        wait (write_index == 544);
        repeat (100) tick();
        if (sd_writes !== 1 || !error[1]) $fatal(1,"corrupt sector committed");
        mount(4'b0001,0,64'd0);
        @(negedge clk); selected_drive = 0; fake_mode = 1;
        repeat (600) tick();
        if (sd_reads !== 1 || image_present[0]) $fatal(1,"ejected drive serviced");
        mount(4'b0100,0,64'd1024);
        if (image_present[2] || !error[0]) $fatal(1,"unsupported ADF size accepted");
        $display("PASS Classic ADF bridge: generic SD read/write, DF0/DF1 routing, delayed ownership, split FIFO, readonly, corruption, eject");
        $finish;
    end
    initial #10000000 $fatal(1,"timeout");
endmodule
