// SPDX-License-Identifier: GPL-3.0-or-later
// Raw-image ATA host for the existing Minimig ide.v task-file interface.
// One native A600 channel, two devices, 512-byte sectors, PIO only.
module classic_ide_host #(
    parameter integer TIMEOUT_BITS = 28
) (
    input  wire        clk,
    input  wire        reset,
    input  wire [2:0]  ide_request,
    output reg  [4:0]  ide_address = 0,
    output reg         ide_write = 0,
    output reg  [15:0] ide_writedata = 0,
    output reg         ide_read = 0,
    input  wire [15:0] ide_readdata,

    output wire [31:0] sd_lba [2],
    output reg  [1:0]  sd_rd = 0,
    output reg  [1:0]  sd_wr = 0,
    input  wire [1:0]  sd_ack,
    input  wire [8:0]  sd_buff_addr,
    input  wire [7:0]  sd_buff_dout,
    input  wire        sd_buff_wr,
    output wire [7:0]  sd_buff_din [2],
    input  wire [1:0]  img_mounted,
    input  wire        img_readonly,
    input  wire [63:0] img_size,
    output reg  [1:0]  drive_present = 0,
    output wire        busy
);
    // Image metadata survives an Amiga reset and also accepts mount events
    // while reset is asserted. img_size/readonly belong to the mounted bit.
    reg [31:0] capacity [2];
    reg [1:0] readonly = 0;
    reg [4:0] heads [2];
    reg [7:0] sectors_per_track [2];
    reg [1:0] multiple_enabled = 0;
    wire [31:0] mounted_sectors = (img_size[63:37] != 0)
                                      ? 32'h10000000 : {4'd0, img_size[36:9]};
    wire [15:0] identify_cylinders [2];
    wire [1:0] geometry_ready;
    genvar geometry_device;
    generate for (geometry_device = 0; geometry_device < 2; geometry_device = geometry_device + 1) begin : geometry
        // Compute on mount, not in the combinational IDENTIFY word mux. Each
        // device has independent progress and retains metadata across reset.
        classic_ide_cylinders cylinders (
            .clk(clk), .load(img_mounted[geometry_device]), .sectors(mounted_sectors),
            .cylinders(identify_cylinders[geometry_device]), .ready(geometry_ready[geometry_device])
        );
    end endgenerate
    integer d;
    initial begin
        for (d = 0; d < 2; d = d + 1) begin
            capacity[d] = 0;
            heads[d] = 16;
            sectors_per_track[d] = 63;
        end
    end

    typedef enum logic [6:0] {
        S_CONFIG, S_CONFIG_DONE, S_IDLE,
        S_REG0, S_REG1, S_REG2, S_REG5, S_DECODE, S_EXECUTE,
        S_RESET_SETUP, S_RESET_POLL, S_RESET_FINISH,
        S_PUBLISH, S_PUBLISH_NEXT,
        S_IDENTIFY, S_IDENTIFY_NEXT,
        S_SD_START, S_SD_ACK, S_SD_DONE,
        S_TX_WAIT, S_TX_WORD, S_TX_NEXT, S_READ_READY,
        S_WAIT_READ, S_WAIT_WRITE,
        S_RX_WORD, S_RX_STORE, S_WRITE_DONE,
        S_VERIFY_DONE,
        S_WRITE_LOW, S_READ_LOW, S_READ_CAPTURE
    } state_t;
    state_t state = S_CONFIG;
    state_t bus_return, publish_return, sd_return;
    reg config_dirty = 1;
    reg reset_servicing = 0;
    reg [15:0] read_result;
    reg [2:0] publish_index;
    reg [7:0] word_index;
    reg [7:0] feature_reg, command_reg, count_reg, sector_reg;
    reg [15:0] cylinder_reg;
    reg [7:0] device_reg;
    reg [7:0] error_reg, status_reg;
    reg [7:0] block_size;
    reg device;
    reg [31:0] current_lba;
    reg [8:0] remaining;
    reg sd_active = 0;
    reg sd_seen_ack = 0;
    reg sd_write_operation = 0;
    reg [TIMEOUT_BITS-1:0] timeout_count = 0;

    assign busy = state != S_IDLE;
    assign sd_lba[0] = current_lba;
    assign sd_lba[1] = current_lba;

    // Two byte-wide dual-port RAMs provide a 512-byte buffer. Port A is the
    // HPS byte bus; port B moves ATA words without changing image byte order.
    wire [15:0] buffer_word;
    wire [15:0] buffer_hps_word;
    reg hps_odd;
    always @(posedge clk) hps_odd <= sd_buff_addr[0];
    // The global HPS buffer bus is also used by the four floppy images.
    // Accept bytes only after this channel's selected image was acknowledged;
    // retain ownership through the final delayed write at ACK deassertion.
    wire hps_buffer_write = sd_active && !sd_write_operation &&
                            (sd_ack[device] || sd_seen_ack) && sd_buff_wr;
    dpram #(8, 8) buffer_low (
        .clock(clk), .address_a(sd_buff_addr[8:1]), .data_a(sd_buff_dout),
        .wren_a(hps_buffer_write && !sd_buff_addr[0]), .q_a(buffer_hps_word[7:0]),
        .address_b(word_index), .data_b(read_result[7:0]),
        .wren_b(state == S_RX_STORE), .q_b(buffer_word[7:0])
    );
    dpram #(8, 8) buffer_high (
        .clock(clk), .address_a(sd_buff_addr[8:1]), .data_a(sd_buff_dout),
        .wren_a(hps_buffer_write && sd_buff_addr[0]), .q_a(buffer_hps_word[15:8]),
        .address_b(word_index), .data_b(read_result[15:8]),
        .wren_b(state == S_RX_STORE), .q_b(buffer_word[15:8])
    );
    assign sd_buff_din[0] = hps_odd ? buffer_hps_word[15:8] : buffer_hps_word[7:0];
    assign sd_buff_din[1] = sd_buff_din[0];

    wire [31:0] decoded_lba = device_reg[6]
        ? {4'd0, device_reg[3:0], cylinder_reg, sector_reg}
        : (({16'd0, cylinder_reg} * heads[device]) + device_reg[3:0])
          * sectors_per_track[device] + {24'd0, sector_reg} - 32'd1;
    wire [8:0] decoded_count = count_reg ? {1'b0, count_reg} : 9'd256;
    wire bad_chs = !device_reg[6] &&
        (!sector_reg || sector_reg > sectors_per_track[device] ||
         {1'b0, device_reg[3:0]} >= heads[device]);
    wire [32:0] decoded_end = {1'b0, decoded_lba} + decoded_count;
    wire bad_range = bad_chs || decoded_end > {1'b0, capacity[device]} ||
                    decoded_lba >= capacity[device];

    // Advertise the implemented features only: 16-bit PIO, LBA28, one sector
    // per READ/WRITE MULTIPLE block, no DMA, LBA48 or write cache.
    function automatic [15:0] identify_word(input [7:0] index);
        begin
            identify_word = 0;
            case (index)
                 0: identify_word = 16'h0040;
                 1: identify_word = identify_cylinders[device];
                 3: identify_word = 16;
                 4: identify_word = 16'd32256;
                 5: identify_word = 512;
                 6: identify_word = 63;
                10: identify_word = 16'h4143; // AC
                11: identify_word = 16'h4c41; // LA
                12: identify_word = 16'h5353; // SS
                13: identify_word = 16'h4943; // IC
                14: identify_word = device ? 16'h3031 : 16'h3030;
                15,16,17,18,19: identify_word = 16'h2020;
                23: identify_word = 16'h3030;
                24: identify_word = 16'h3031;
                25,26: identify_word = 16'h2020;
                27: identify_word = 16'h414d; // AMIGA CLASSIC RAW HDF
                28: identify_word = 16'h4947;
                29: identify_word = 16'h4120;
                30: identify_word = 16'h434c;
                31: identify_word = 16'h4153;
                32: identify_word = 16'h5349;
                33: identify_word = 16'h4320;
                34: identify_word = 16'h5241;
                35: identify_word = 16'h5720;
                36: identify_word = 16'h4844;
                37: identify_word = 16'h4620;
                38,39,40,41,42,43,44,45,46: identify_word = 16'h2020;
                47: identify_word = 16'h8001;
                49: identify_word = 16'h0200;
                50: identify_word = 16'h4000;
                51: identify_word = 16'h0200;
                59: identify_word = {7'd0, multiple_enabled[device], 7'd0, multiple_enabled[device]};
                60: identify_word = capacity[device][15:0];
                61: identify_word = capacity[device][31:16];
                80: identify_word = 16'h000e; // ATA-1/2/3 subset
                default: identify_word = 0;
            endcase
        end
    endfunction

    task automatic write_reg(input [3:0] address_in, input [15:0] data_in,
                             input state_t return_to);
        begin
            ide_address <= {1'b0, address_in};
            ide_writedata <= data_in;
            ide_write <= 1;
            bus_return <= return_to;
            state <= S_WRITE_LOW;
        end
    endtask

    task automatic read_reg(input [3:0] address_in, input state_t return_to);
        begin
            ide_address <= {1'b0, address_in};
            ide_read <= 1;
            bus_return <= return_to;
            state <= S_READ_LOW;
        end
    endtask

    task automatic publish(input state_t return_to);
        begin
            publish_index <= 0;
            publish_return <= return_to;
            state <= S_PUBLISH;
        end
    endtask

    task automatic abort_command(input [7:0] ata_error);
        begin
            error_reg <= ata_error;
            status_reg <= 8'h45; // RDY | IRQ | ERR
            block_size <= 0;
            sd_rd <= 0;
            sd_wr <= 0;
            sd_active <= 0;
            publish(S_IDLE);
        end
    endtask

    task automatic next_sector;
        begin
            current_lba <= current_lba + 1'd1;
            if (device_reg[6]) begin
                {device_reg[3:0], cylinder_reg, sector_reg} <=
                    {device_reg[3:0], cylinder_reg, sector_reg} + 1'd1;
            end else if (sector_reg == sectors_per_track[device]) begin
                sector_reg <= 1;
                if ({1'b0, device_reg[3:0]} == heads[device] - 1'd1) begin
                    device_reg[3:0] <= 0;
                    cylinder_reg <= cylinder_reg + 1'd1;
                end else device_reg[3:0] <= device_reg[3:0] + 1'd1;
            end else sector_reg <= sector_reg + 1'd1;
        end
    endtask

    always @(posedge clk) begin
        for (integer n = 0; n < 2; n = n + 1) begin
            if (img_mounted[n]) begin
                capacity[n] <= mounted_sectors;
                readonly[n] <= img_readonly;
                drive_present[n] <= mounted_sectors != 0;
                heads[n] <= 16;
                sectors_per_track[n] <= 63;
                multiple_enabled[n] <= 0;
            end
        end
        if (|img_mounted) config_dirty <= 1;

        ide_write <= 0;
        ide_read <= 0;
        if (state == S_SD_START || state == S_SD_ACK || state == S_SD_DONE) timeout_count <= timeout_count + 1'd1;
        else timeout_count <= 0;

        if (reset) begin
            state <= S_CONFIG;
            sd_rd <= 0;
            sd_wr <= 0;
            sd_active <= 0;
            sd_seen_ack <= 0;
            reset_servicing <= 0;
            multiple_enabled <= 0;
        end else if (ide_request == 3'b110 && !reset_servicing && state != S_CONFIG && state != S_CONFIG_DONE) begin
            // Software SRST may interrupt a data command. Finish draining an
            // already acknowledged HPS transfer before returning ATA ready.
            reset_servicing <= 1;
            sd_rd <= 0;
            sd_wr <= 0;
            sd_active <= 0;
            multiple_enabled <= 0;
            state <= S_RESET_SETUP;
        end else if ((state == S_SD_START || state == S_SD_ACK || state == S_SD_DONE) && &timeout_count) begin
            abort_command(8'h40); // UNC: no transport completion
        end else begin
            case (state)
                S_CONFIG: begin
                    // Set both presence bits, disable HOB and the CPU wait
                    // extension. Gayle uses normal PIO polling/interrupts.
                    write_reg(6, {6'd0, 2'b10, 3'b100, drive_present[1], 3'b100, drive_present[0]}, S_CONFIG_DONE);
                end
                S_CONFIG_DONE: begin
                    if (!(|img_mounted)) config_dirty <= 0;
                    state <= S_IDLE;
                end
                S_IDLE: begin
                    if (config_dirty) state <= S_CONFIG;
                    else if (ide_request == 3'b100) read_reg(0, S_REG0);
                    else if (ide_request == 3'b101) abort_command(8'h04);
                end
                S_REG0: begin feature_reg <= read_result[15:8]; read_reg(1, S_REG1); end
                S_REG1: begin
                    sector_reg <= read_result[15:8]; count_reg <= read_result[7:0];
                    read_reg(2, S_REG2);
                end
                S_REG2: begin cylinder_reg <= read_result; read_reg(5, S_REG5); end
                S_REG5: begin
                    command_reg <= read_result[15:8]; device_reg <= read_result[7:0];
                    device <= read_result[4]; error_reg <= 0; block_size <= 0;
                    state <= S_DECODE;
                end
                S_DECODE: begin
                    current_lba <= decoded_lba;
                    remaining <= decoded_count;
                    state <= S_EXECUTE;
                end
                S_EXECUTE: begin
                    if (!drive_present[device]) abort_command(8'h04);
                    else case (command_reg)
                        8'hec: begin word_index <= 0; state <= S_IDENTIFY; end
                        8'h20,8'h21,8'h30,8'h31,8'hc4,8'hc5,8'h40,8'h41: begin
                            if (bad_range) abort_command(8'h10);
                            else if ((command_reg == 8'hc4 || command_reg == 8'hc5) && !multiple_enabled[device]) abort_command(8'h04);
                            else if ((command_reg == 8'h30 || command_reg == 8'h31 || command_reg == 8'hc5) && readonly[device]) abort_command(8'h04);
                            else begin
                                if (command_reg == 8'h30 || command_reg == 8'h31 || command_reg == 8'hc5) begin
                                    block_size <= 1; status_reg <= 8'h58;
                                    publish(S_WAIT_WRITE);
                                end else begin
                                    sd_write_operation <= 0;
                                    sd_return <= (command_reg == 8'h40 || command_reg == 8'h41) ? S_VERIFY_DONE : S_TX_WAIT;
                                    word_index <= 0;
                                    state <= S_SD_START;
                                end
                            end
                        end
                        8'hc6: begin
                            if (count_reg > 1) abort_command(8'h04);
                            else begin multiple_enabled[device] <= count_reg[0]; status_reg <= 8'h54; publish(S_IDLE); end
                        end
                        8'h91: begin
                            if (!count_reg) abort_command(8'h04);
                            else begin
                                heads[device] <= {1'b0, device_reg[3:0]} + 5'd1;
                                sectors_per_track[device] <= count_reg;
                                status_reg <= 8'h54; publish(S_IDLE);
                            end
                        end
                        8'h90: begin error_reg <= 1; status_reg <= 8'h54; publish(S_IDLE); end
                        8'hef: begin
                            // PIO transfer mode selection and disabling an
                            // already absent write cache need no hardware change.
                            if ((feature_reg == 8'h03 && (count_reg == 0 || count_reg == 1 || (count_reg >= 8'h08 && count_reg <= 8'h0c))) || feature_reg == 8'h82) begin
                                status_reg <= 8'h54; publish(S_IDLE);
                            end else abort_command(8'h04);
                        end
                        8'h10,8'h11,8'h12,8'h13,8'h14,8'h15,8'h16,8'h17,
                        8'h18,8'h19,8'h1a,8'h1b,8'h1c,8'h1d,8'h1e,8'h1f: begin
                            cylinder_reg <= 0; status_reg <= 8'h54; publish(S_IDLE);
                        end
                        8'h70,8'he0,8'he1,8'he2,8'he3,8'he6,8'he7: begin
                            // No pending writes or local write cache remain
                            // when another command can be accepted. Generic SD
                            // provides no separate host-filesystem fsync opcode.
                            status_reg <= 8'h54; publish(S_IDLE);
                        end
                        default: abort_command(8'h04);
                    endcase
                end
                S_RESET_SETUP: if (!(|sd_ack)) begin
                    device <= 0; device_reg <= 8'ha0;
                    count_reg <= 1; sector_reg <= 1;
                    cylinder_reg <= drive_present[0] ? 16'd0 : 16'hffff;
                    error_reg <= 1; block_size <= 0; status_reg <= 8'h80;
                    publish(S_RESET_POLL);
                end
                S_RESET_POLL: begin
                    if (ide_request == 0) begin status_reg <= 8'h50; publish(S_RESET_FINISH); end
                    else write_reg(5, {8'h80, 8'ha0}, S_RESET_POLL);
                end
                S_RESET_FINISH: begin reset_servicing <= 0; state <= S_IDLE; end
                S_PUBLISH: begin
                    case (publish_index)
                        0: write_reg(0, {error_reg, block_size}, S_PUBLISH_NEXT);
                        1: write_reg(1, {sector_reg, count_reg}, S_PUBLISH_NEXT);
                        2: write_reg(2, cylinder_reg, S_PUBLISH_NEXT);
                        3: write_reg(3, 16'd0, S_PUBLISH_NEXT);
                        4: write_reg(4, 16'd0, S_PUBLISH_NEXT);
                        5: write_reg(5, {status_reg, device_reg}, S_PUBLISH_NEXT);
                        default: state <= S_IDLE;
                    endcase
                end
                S_PUBLISH_NEXT: begin
                    if (publish_index == 5) state <= publish_return;
                    else begin publish_index <= publish_index + 1'd1; state <= S_PUBLISH; end
                end
                // A just-mounted image can still be calculating geometry.
                // Keep ATA busy and emit no FIFO word until it is complete.
                // ready also falls during load, including the completion edge.
                S_IDENTIFY: if (geometry_ready[device]) write_reg(15, identify_word(word_index), S_IDENTIFY_NEXT);
                S_IDENTIFY_NEXT: begin
                    if (word_index == 255) begin
                        block_size <= 1; status_reg <= 8'h5e; count_reg <= 0;
                        publish(S_IDLE);
                    end else begin word_index <= word_index + 1'd1; state <= S_IDENTIFY; end
                end
                S_SD_START: if (!(|sd_ack)) begin
                    sd_active <= 1;
                    sd_seen_ack <= 0;
                    if (sd_write_operation) sd_wr[device] <= 1;
                    else sd_rd[device] <= 1;
                    state <= S_SD_ACK;
                end
                S_SD_ACK: if (sd_ack[device]) begin
                    sd_seen_ack <= 1;
                    sd_rd <= 0; sd_wr <= 0; state <= S_SD_DONE;
                end
                S_SD_DONE: if (!sd_ack[device]) begin sd_active <= 0; sd_seen_ack <= 0; state <= sd_return; end
                S_TX_WAIT: state <= S_TX_WORD;
                S_TX_WORD: write_reg(15, buffer_word, S_TX_NEXT);
                S_TX_NEXT: begin
                    if (word_index == 255) state <= S_READ_READY;
                    else begin word_index <= word_index + 1'd1; state <= S_TX_WAIT; end
                end
                S_READ_READY: begin
                    remaining <= remaining - 1'd1;
                    count_reg <= remaining[7:0] - 1'd1;
                    block_size <= 1;
                    status_reg <= (remaining == 1) ? 8'h5e : 8'h5c;
                    publish((remaining == 1) ? S_IDLE : S_WAIT_READ);
                end
                S_WAIT_READ: if (ide_request == 3'b101) begin
                    next_sector(); word_index <= 0; sd_write_operation <= 0;
                    sd_return <= S_TX_WAIT; state <= S_SD_START;
                end
                S_WAIT_WRITE: if (ide_request == 3'b101) begin
                    // A non-data management access resets ide.v's FIFO index
                    // after the preceding task-file publication.
                    word_index <= 0; read_reg(0, S_RX_WORD);
                end
                S_RX_WORD: read_reg(15, S_RX_STORE);
                S_RX_STORE: begin
                    if (word_index == 255) begin
                        sd_write_operation <= 1; sd_return <= S_WRITE_DONE; state <= S_SD_START;
                    end else begin word_index <= word_index + 1'd1; state <= S_RX_WORD; end
                end
                S_WRITE_DONE: begin
                    remaining <= remaining - 1'd1;
                    count_reg <= remaining[7:0] - 1'd1;
                    if (remaining == 1) begin block_size <= 0; status_reg <= 8'h54; publish(S_IDLE); end
                    else begin
                        next_sector(); block_size <= 1; status_reg <= 8'h5c; publish(S_WAIT_WRITE);
                    end
                end
                S_VERIFY_DONE: begin
                    remaining <= remaining - 1'd1;
                    count_reg <= remaining[7:0] - 1'd1;
                    if (remaining == 1) begin block_size <= 0; status_reg <= 8'h54; publish(S_IDLE); end
                    else begin next_sector(); state <= S_SD_START; end
                end
                S_WRITE_LOW: state <= bus_return;
                S_READ_LOW: state <= S_READ_CAPTURE;
                S_READ_CAPTURE: begin read_result <= ide_readdata; state <= bus_return; end
                default: state <= S_CONFIG;
            endcase
        end
    end
endmodule

// Exact mount-time geometry calculation. Restoring division consumes one
// numerator bit per clock: the remainder stays below 1008, so the only
// arithmetic in a step is an 11-bit comparison/subtraction. The result has
// the same floor/minimum/saturation semantics as the former capacity / 1008.
// There is deliberately no Amiga reset input: mounted metadata survives it.
module classic_ide_cylinders (
    input wire clk,
    input wire load,
    input wire [31:0] sectors,
    output reg [15:0] cylinders = 0,
    output wire ready
);
    reg [31:0] quotient = 0;
    reg [9:0] remainder = 0;
    reg [5:0] bits_left = 0;
    reg nonempty = 0;
    wire [10:0] trial = {remainder, quotient[31]};
    wire take = trial >= 11'd1008;
    wire [10:0] reduced = trial - 11'd1008;
    wire [31:0] next_quotient = {quotient[30:0], take};
    assign ready = bits_left == 0 && !load;

    always @(posedge clk) begin
        // A replacement mount supersedes any unfinished result, including
        // a load on what would otherwise be the final division clock.
        if (load) begin
            quotient <= sectors;
            remainder <= 0;
            bits_left <= 32;
            nonempty <= |sectors;
        end else if (bits_left != 0) begin
            quotient <= next_quotient;
            remainder <= take ? reduced[9:0] : trial[9:0];
            bits_left <= bits_left - 1'd1;
            if (bits_left == 1) begin
                if (|next_quotient[31:16]) cylinders <= 16'hffff;
                else if (|next_quotient[15:0]) cylinders <= next_quotient[15:0];
                else cylinders <= nonempty ? 16'd1 : 16'd0;
            end
        end
    end
endmodule
