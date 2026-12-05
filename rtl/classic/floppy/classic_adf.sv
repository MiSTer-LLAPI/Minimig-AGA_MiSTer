// SPDX-License-Identifier: GPL-3.0-or-later
// Amiga Classic standard 880 KiB ADF bridge for the generic MiSTer SD service.
// Paula's original three-word command/status protocol is kept inside the FPGA.
// Sector format follows Main_MiSTer minimig_fdd.cpp (Dennis van Weeren,
// Jakub Bednarski and contributors), revision 6e943e565776eef92f198bf2d60fae41c66c1cf7.
module classic_adf #(
    parameter integer POLL_CYCLES = 512
) (
    input  wire clk,
    input  wire reset,
    input  wire [3:0] img_mounted,
    input  wire img_readonly,
    input  wire [63:0] img_size,
    output wire [31:0] sd_lba [4],
    output reg  [3:0] sd_rd = 0,
    output reg  [3:0] sd_wr = 0,
    input  wire [3:0] sd_ack,
    input  wire [8:0] sd_buff_addr,
    input  wire [7:0] sd_buff_dout,
    input  wire sd_buff_wr,
    output wire [7:0] sd_buff_din [4],

    output wire bus_req,
    input  wire bus_grant,
    output wire io_fpga,
    output reg  io_strobe = 0,
    output wire [15:0] io_din,
    input  wire [15:0] io_dout,
    input  wire io_wait,
    output reg  [3:0] image_present = 0,
    output reg  [3:0] image_writable = 0,
    // Sticky diagnostics: unsupported image, corrupt/incomplete sector,
    // write protected/unmounted write, media changed during an operation.
    output reg  [3:0] error = 0
);
    reg [7:0] media_epoch [4];
    reg [3:0] sector_pos [4];
    reg [7:0] last_track [4];
    reg [3:0] track_known = 0, last_bit = 0;
    initial begin
        for (integer k = 0; k < 4; k = k + 1) begin
            media_epoch[k] = 0;
            sector_pos[k] = 0;
            last_track[k] = 0;
        end
    end
    // Mounted media survives guest resets. Paula is informed again at every
    // poll, including the first poll after a reset has cleared its drive flags.
    always @(posedge clk) begin
        for (integer k = 0; k < 4; k = k + 1) begin
            if (img_mounted[k]) begin
                image_present[k] <= img_size == 64'd901120;
                image_writable[k] <= (img_size == 64'd901120) && !img_readonly;
                media_epoch[k] <= media_epoch[k] + 1'd1;
            end
        end
    end

    localparam IDLE=0, PRESENT_BEGIN=1, PRESENT_SEND=2, PRESENT_WAIT=3,
               POLL_BEGIN=4, HEADER_SEND=5, HEADER_WAIT=6, DECIDE=7,
               SD_READ_BEGIN=8, SD_READ_ACK=9, SD_READ_DONE=10,
               ENCODE_START=11, ENCODE_SEND=12, ENCODE_WAIT=13, ENCODE_ADVANCE=14, ENCODE_FINISH=15,
               WRITE_SEND=16, WRITE_WAIT=17, WRITE_PARSE=18, WRITE_DECIDE=19,
               SD_WRITE_BEGIN=20, SD_WRITE_ACK=21, SD_WRITE_DONE=22;
    reg [4:0] state = IDLE;
    reg [15:0] poll_timer = 0;
    reg transaction = 0;
    reg [1:0] header_index;
    reg [15:0] poll_status, poll_count, poll_sync;
    wire [1:0] selected_drive = poll_status[15:14];
    wire [7:0] selected_track = poll_status[7:0];
    wire [3:0] selected_sector = (track_known[selected_drive] && last_track[selected_drive] == selected_track) ? sector_pos[selected_drive] : 4'd0;

    reg [1:0] op_drive;
    reg [7:0] op_track, op_epoch;
    reg [3:0] op_sector;
    reg [31:0] op_lba;
    reg cache_valid = 0;
    reg [9:0] loaded_bytes = 0;
    reg [1:0] read_tail = 0;
    reg write_context_valid = 0;
    reg [1:0] write_drive;
    reg [7:0] write_track, write_epoch;
    reg [11:0] write_remaining;
    reg encoder_last;

    assign bus_req = transaction;
    assign io_fpga = transaction && bus_grant;
    reg [15:0] word_tx = 0, word_rx;
    reg word_start = 0, word_done = 0;
    reg [1:0] word_state = 0;
    wire word_busy = word_state != 0;
    assign io_din = word_tx;
    // A word is complete only after Paula has asserted and released IO_WAIT.
    // Ownership is held through that handshake; no combinational pulse is used.
    always @(posedge clk) begin
        io_strobe <= 0;
        word_done <= 0;
        if (reset || !io_fpga) word_state <= 0;
        else case (word_state)
            0: if (word_start) begin io_strobe <= 1; word_state <= 1; end
            1: if (io_wait) word_state <= 2;
            2: if (!io_wait) begin word_rx <= io_dout; word_done <= 1; word_state <= 0; end
            default: word_state <= 0;
        endcase
    end

    reg load_clear = 0, enc_start = 0, enc_take = 0, dec_reset = 0, dec_valid = 0, codec_abort = 0;
    // hps_io pipelines sd_buff_wr: the final byte may arrive after sd_ack
    // falls. Keep the read buffer owned for a short drain interval, then
    // validate that the complete 512-byte block was received.
    wire load_wr = sd_buff_wr && ((state == SD_READ_ACK && sd_ack[op_drive]) ||
                                 (state == SD_READ_DONE && (sd_ack[op_drive] || sd_ack == 0)));
    wire host_read = state == SD_WRITE_ACK || state == SD_WRITE_DONE;
    wire [7:0] host_data;
    wire enc_valid, enc_last, enc_done, enc_last_bit, dec_ready, dec_commit, dec_error;
    wire [15:0] enc_word;
    wire [3:0] dec_sector;
    classic_mfm_sector codec (
        .clk(clk), .reset(reset || codec_abort),
        .load_clear(load_clear), .load_wr(load_wr), .load_addr(sd_buff_addr), .load_data(sd_buff_dout),
        .host_read(host_read), .host_addr(sd_buff_addr), .host_data(host_data),
        .enc_start(enc_start), .enc_track(op_track), .enc_sector(op_sector), .enc_sync(poll_sync),
        .enc_previous_bit(last_bit[op_drive]), .enc_valid(enc_valid), .enc_word(enc_word),
        .enc_take(enc_take), .enc_last(enc_last), .enc_done(enc_done), .enc_last_bit(enc_last_bit),
        .dec_reset(dec_reset), .dec_track(write_track), .dec_valid(dec_valid), .dec_word(word_rx),
        .dec_ready(dec_ready), .dec_commit(dec_commit), .dec_sector(dec_sector), .dec_error(dec_error)
    );
    genvar n;
    generate for (n = 0; n < 4; n = n + 1) begin : sd_ports
        assign sd_lba[n] = op_lba;
        assign sd_buff_din[n] = host_data;
    end endgenerate

    always @(posedge clk) begin
        word_start <= 0;
        load_clear <= 0;
        enc_start <= 0;
        enc_take <= 0;
        dec_valid <= 0;
        dec_reset <= 0;
        codec_abort <= 0;
        if (load_wr) loaded_bytes <= loaded_bytes + 1'd1;
        if (dec_error) error[1] <= 1;
        if (reset) begin
            state <= IDLE;
            poll_timer <= 0;
            transaction <= 0;
            sd_rd <= 0;
            sd_wr <= 0;
            cache_valid <= 0;
            write_context_valid <= 0;
            track_known <= 0;
            last_bit <= 0;
            error <= 0;
        end else begin
            case (state)
                IDLE: begin
                    transaction <= 0;
                    if (poll_timer != 0) poll_timer <= poll_timer - 1'd1;
                    else state <= PRESENT_BEGIN;
                end
                PRESENT_BEGIN: begin transaction <= 1; state <= PRESENT_SEND; end
                PRESENT_SEND: if (bus_grant && !word_busy) begin
                    word_tx <= {4'h1,4'd0,image_writable,image_present};
                    word_start <= 1;
                    state <= PRESENT_WAIT;
                end
                PRESENT_WAIT: if (word_done) begin transaction <= 0; state <= POLL_BEGIN; end
                POLL_BEGIN: begin transaction <= 1; header_index <= 0; state <= HEADER_SEND; end
                HEADER_SEND: if (bus_grant && !word_busy) begin
                    word_tx <= 0;
                    word_start <= 1;
                    state <= HEADER_WAIT;
                end
                HEADER_WAIT: if (word_done) begin
                    if (header_index == 0) begin
                        poll_status <= word_rx;
                        if (!word_rx[9]) begin
                            write_context_valid <= 0;
                            dec_reset <= 1;
                        end else if (!write_context_valid || write_drive != word_rx[15:14] ||
                                     write_track != word_rx[7:0] || write_epoch != media_epoch[word_rx[15:14]]) begin
                            write_context_valid <= 1;
                            write_drive <= word_rx[15:14];
                            write_track <= word_rx[7:0];
                            write_epoch <= media_epoch[word_rx[15:14]];
                            dec_reset <= 1;
                        end
                    end
                    if (header_index == 1) begin
                        // Match the existing standard-ADF Copylock workaround.
                        poll_sync <= (word_rx == 0 || word_rx == 16'h8914 || word_rx == 16'ha144) ? 16'h4489 : word_rx;
                    end
                    if (header_index == 2) begin poll_count <= word_rx; state <= DECIDE; end
                    else begin header_index <= header_index + 1'd1; state <= HEADER_SEND; end
                end
                DECIDE: begin
                    if (poll_status[9] && poll_count[11:0] != 0) begin
                        write_remaining <= poll_count[11:0];
                        cache_valid <= 0;
                        track_known[selected_drive] <= 0;
                        state <= WRITE_SEND;
                    end else if (poll_status[8] && image_present[selected_drive] && selected_track < 160) begin
                        if (cache_valid && op_drive == selected_drive && op_track == selected_track &&
                            op_sector == selected_sector && op_epoch == media_epoch[selected_drive] && !img_mounted[selected_drive]) begin
                            state <= ENCODE_START;
                        end else begin
                            transaction <= 0;
                            cache_valid <= 0;
                            op_drive <= selected_drive;
                            op_track <= selected_track;
                            op_sector <= selected_sector;
                            op_epoch <= media_epoch[selected_drive];
                            op_lba <= ({24'd0,selected_track} * 32'd11) + {28'd0,selected_sector};
                            if (!track_known[selected_drive] || last_track[selected_drive] != selected_track) begin
                                track_known[selected_drive] <= 1;
                                last_track[selected_drive] <= selected_track;
                                sector_pos[selected_drive] <= 0;
                                last_bit[selected_drive] <= 0;
                            end
                            state <= SD_READ_BEGIN;
                        end
                    end else begin
                        transaction <= 0;
                        poll_timer <= POLL_CYCLES;
                        state <= IDLE;
                    end
                end
                SD_READ_BEGIN: begin
                    loaded_bytes <= 0;
                    read_tail <= 0;
                    load_clear <= 1;
                    sd_rd <= 4'b0001 << op_drive;
                    state <= SD_READ_ACK;
                end
                SD_READ_ACK: begin
                    if (sd_ack[op_drive]) begin sd_rd <= 0; state <= SD_READ_DONE; end
                    else if (op_epoch != media_epoch[op_drive] || img_mounted[op_drive]) begin
                        sd_rd <= 0; error[3] <= 1; state <= IDLE;
                    end
                end
                SD_READ_DONE: begin
                    if (sd_ack[op_drive]) read_tail <= 0;
                    else if (read_tail != 3) read_tail <= read_tail + 1'd1;
                    else begin
                        if (loaded_bytes == 512 && op_epoch == media_epoch[op_drive] &&
                            image_present[op_drive] && !img_mounted[op_drive]) cache_valid <= 1;
                        else begin cache_valid <= 0; error[1] <= 1; end
                        state <= POLL_BEGIN;
                    end
                end
                ENCODE_START: begin enc_start <= 1; state <= ENCODE_SEND; end
                ENCODE_SEND: begin
                    if (op_epoch != media_epoch[op_drive] || img_mounted[op_drive] || !image_present[op_drive]) begin
                        transaction <= 0; cache_valid <= 0; codec_abort <= 1; error[3] <= 1; state <= IDLE;
                    end else if (enc_valid && !word_busy && bus_grant) begin
                        word_tx <= enc_word;
                        word_start <= 1;
                        encoder_last <= enc_last;
                        state <= ENCODE_WAIT;
                    end
                end
                ENCODE_WAIT: if (word_done) begin enc_take <= 1; state <= ENCODE_ADVANCE; end
                ENCODE_ADVANCE: state <= encoder_last ? ENCODE_FINISH : ENCODE_SEND;
                ENCODE_FINISH: begin
                    transaction <= 0;
                    cache_valid <= 0;
                    sector_pos[op_drive] <= (op_sector == 10) ? 4'd0 : op_sector + 1'd1;
                    last_bit[op_drive] <= enc_last_bit;
                    poll_timer <= 0;
                    state <= IDLE;
                end
                WRITE_SEND: if (dec_ready && !word_busy && bus_grant) begin
                    word_tx <= 0;
                    word_start <= 1;
                    state <= WRITE_WAIT;
                end
                WRITE_WAIT: if (word_done) begin
                    dec_valid <= 1;
                    write_remaining <= write_remaining - 1'd1;
                    state <= WRITE_PARSE;
                end
                WRITE_PARSE: state <= WRITE_DECIDE;
                WRITE_DECIDE: begin
                    if (dec_commit && image_present[write_drive] && image_writable[write_drive] &&
                        write_epoch == media_epoch[write_drive] && !img_mounted[write_drive]) begin
                        transaction <= 0;
                        op_drive <= write_drive;
                        op_track <= write_track;
                        op_epoch <= write_epoch;
                        op_lba <= ({24'd0,write_track} * 32'd11) + {28'd0,dec_sector};
                        state <= SD_WRITE_BEGIN;
                    end else begin
                        if (dec_commit) error[2] <= 1;
                        if (write_remaining == 0) begin transaction <= 0; poll_timer <= 0; state <= IDLE; end
                        else state <= WRITE_SEND;
                    end
                end
                SD_WRITE_BEGIN: begin
                    if (op_epoch == media_epoch[op_drive] && image_writable[op_drive] && !img_mounted[op_drive]) begin
                        sd_wr <= 4'b0001 << op_drive;
                        state <= SD_WRITE_ACK;
                    end else begin error[3] <= 1; state <= IDLE; end
                end
                SD_WRITE_ACK: begin
                    if (sd_ack[op_drive]) begin sd_wr <= 0; state <= SD_WRITE_DONE; end
                    else if (op_epoch != media_epoch[op_drive] || img_mounted[op_drive]) begin
                        sd_wr <= 0; error[3] <= 1; state <= IDLE;
                    end
                end
                SD_WRITE_DONE: if (!sd_ack[op_drive]) begin poll_timer <= 0; state <= IDLE; end
                default: begin state <= IDLE; transaction <= 0; end
            endcase
            for (integer k = 0; k < 4; k = k + 1) begin
                if (img_mounted[k]) begin
                    track_known[k] <= 0;
                    if (img_size != 0 && img_size != 64'd901120) error[0] <= 1;
                end
            end
        end
    end
endmodule
