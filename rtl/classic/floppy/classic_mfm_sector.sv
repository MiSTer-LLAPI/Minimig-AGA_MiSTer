// SPDX-License-Identifier: GPL-3.0-or-later
// Amiga Classic ADF sector codec.
// Format and clock-bit algorithm adapted from Main_MiSTer minimig_fdd.cpp:
// Copyright 2005-2007 Dennis van Weeren; Copyright 2008-2009 Jakub Bednarski.
// Reference revision: 6e943e565776eef92f198bf2d60fae41c66c1cf7.
// One standard ADF sector contains 512 bytes, encoded odd bits then even bits.
module classic_mfm_sector (
    input  wire        clk,
    input  wire        reset,
    input  wire        load_clear,
    input  wire        load_wr,
    input  wire [8:0]  load_addr,
    input  wire [7:0]  load_data,
    input  wire        host_read,
    input  wire [8:0]  host_addr,
    output wire [7:0]  host_data,

    input  wire        enc_start,
    input  wire [7:0]  enc_track,
    input  wire [3:0]  enc_sector,
    input  wire [15:0] enc_sync,
    input  wire        enc_previous_bit,
    output reg         enc_valid = 0,
    output wire [15:0] enc_word,
    input  wire        enc_take,
    output wire        enc_last,
    output reg         enc_done = 0,
    output reg         enc_last_bit = 0,

    input  wire        dec_reset,
    input  wire [7:0]  dec_track,
    input  wire        dec_valid,
    input  wire [15:0] dec_word,
    output reg         dec_ready = 1,
    output reg         dec_commit = 0,
    output reg  [3:0]  dec_sector = 0,
    output reg         dec_error = 0
);
    reg [7:0] bytes_hi [0:255];
    reg [7:0] bytes_lo [0:255];
    reg [15:0] ram_q;
    reg host_low;
    reg [31:0] read_checksum = 0;
    reg enc_active = 0;
    reg [9:0] enc_index = 0;
    reg [7:0] read_track;
    reg [3:0] read_sector;
    reg [15:0] read_sync;
    reg previous_bit;
    reg [1:0] dec_state = 0;
    reg [9:0] dec_index = 0;
    reg [31:0] header_odd, checksum_odd, header_checksum, data_checksum, expected_data_checksum;
    reg [15:0] header_even_hi, checksum_even_hi;
    wire decode_field = dec_valid && dec_ready && (dec_state == 2);
    wire decode_data = decode_field && dec_index >= 28;
    wire [7:0] decode_addr = dec_index[7:0] - 8'd28;
    wire [15:0] masked_word = dec_word & 16'h5555;
    wire [15:0] decoded_data = dec_index < 284 ? (masked_word << 1) : ram_q | masked_word;
    wire [7:0] ram_addr = host_read ? host_addr[8:1] :
                            enc_active ? enc_index[7:0] - 8'd32 : decode_addr;
    wire [31:0] checksum_word = dec_index[0] ? {16'd0,masked_word} : {masked_word,16'd0};
    wire [31:0] decoded_header = (header_odd << 1) | {header_even_hi,masked_word};
    wire [31:0] decoded_checksum = (checksum_odd << 1) | {checksum_even_hi,masked_word};

    always @(posedge clk) begin
        ram_q <= {bytes_hi[ram_addr],bytes_lo[ram_addr]};
        host_low <= host_addr[0];
        if (load_wr) begin
            if (load_addr[0]) bytes_lo[load_addr[8:1]] <= load_data;
            else bytes_hi[load_addr[8:1]] <= load_data;
        end else if (decode_data) begin
            bytes_hi[decode_addr] <= decoded_data[15:8];
            bytes_lo[decode_addr] <= decoded_data[7:0];
        end
        if (load_clear) read_checksum <= 0;
        else if (load_wr) begin
            case (load_addr[1:0])
                0: read_checksum[31:24] <= read_checksum[31:24] ^ ((load_data ^ (load_data >> 1)) & 8'h55);
                1: read_checksum[23:16] <= read_checksum[23:16] ^ ((load_data ^ (load_data >> 1)) & 8'h55);
                2: read_checksum[15:8]  <= read_checksum[15:8]  ^ ((load_data ^ (load_data >> 1)) & 8'h55);
                3: read_checksum[7:0]   <= read_checksum[7:0]   ^ ((load_data ^ (load_data >> 1)) & 8'h55);
            endcase
        end
    end
    assign host_data = host_low ? ram_q[7:0] : ram_q[15:8];

    wire [31:0] header = {8'hff,read_track,{4'd0,read_sector},(8'd11 - {4'd0,read_sector})};
    wire [31:0] hsum = (header ^ (header >> 1)) & 32'h55555555;
    reg [15:0] raw_word;
    always @* begin
        raw_word = 0;
        case (enc_index)
            4: raw_word = header[31:16] >> 1;
            5: raw_word = header[15:0] >> 1;
            6: raw_word = header[31:16];
            7: raw_word = header[15:0];
            26: raw_word = hsum[31:16];
            27: raw_word = hsum[15:0];
            30: raw_word = read_checksum[31:16];
            31: raw_word = read_checksum[15:0];
            default: begin
                if (enc_index >= 32 && enc_index < 288) raw_word = ram_q >> 1;
                else if (enc_index >= 288 && enc_index < 544) raw_word = ram_q;
            end
        endcase
    end
    wire [15:0] data_bits = raw_word & 16'h5555;
    wire [15:0] clock_bits = ~((data_bits << 1) | (data_bits >> 1) | {previous_bit,15'd0}) & 16'haaaa;
    assign enc_word = (enc_index == 2 || enc_index == 3) ? read_sync : data_bits | clock_bits;
    assign enc_last = enc_index == ((read_sector == 10) ? 10'd893 : 10'd543);
    always @(posedge clk) begin
        enc_done <= 0;
        if (reset) begin
            enc_active <= 0;
            enc_valid <= 0;
        end else if (enc_start) begin
            enc_active <= 1;
            enc_valid <= 0;
            enc_index <= 0;
            read_track <= enc_track;
            read_sector <= enc_sector;
            read_sync <= enc_sync;
            previous_bit <= enc_previous_bit;
        end else if (enc_active) begin
            // Allow the registered RAM output to follow each new word index.
            if (!enc_valid) enc_valid <= 1;
            else if (enc_take) begin
                enc_valid <= 0;
                previous_bit <= enc_word[0];
                enc_last_bit <= enc_word[0];
                if (enc_last) begin
                    enc_active <= 0;
                    enc_done <= 1;
                end else enc_index <= enc_index + 1'd1;
            end
        end
    end

    always @(posedge clk) begin
        dec_commit <= 0;
        dec_error <= 0;
        if (reset || dec_reset) begin
            dec_state <= 0;
            dec_index <= 0;
            dec_ready <= 1;
        end else if (!dec_ready) dec_ready <= 1;
        else if (dec_valid) begin
            dec_ready <= 0;
            case (dec_state)
                0: if (dec_word == 16'h4489) dec_state <= 1;
                1: begin
                    if (dec_word == 16'h4489) begin
                        dec_state <= 2;
                        dec_index <= 0;
                        header_checksum <= 0;
                    end else dec_state <= 0;
                end
                2: begin
                    dec_index <= dec_index + 1'd1;
                    if (dec_index < 20) header_checksum <= header_checksum ^ checksum_word;
                    case (dec_index)
                        0: header_odd[31:16] <= masked_word;
                        1: header_odd[15:0] <= masked_word;
                        2: header_even_hi <= masked_word;
                        3: begin
                            dec_sector <= decoded_header[11:8];
                            if (decoded_header[31:24] != 8'hff || decoded_header[23:16] != dec_track ||
                                decoded_header[23:16] >= 160 || decoded_header[15:8] > 10 ||
                                decoded_header[7:0] == 0 || decoded_header[7:0] > 11) begin
                                dec_state <= 0;
                                dec_error <= 1;
                            end
                        end
                        20,24: checksum_odd[31:16] <= masked_word;
                        21,25: checksum_odd[15:0] <= masked_word;
                        22,26: checksum_even_hi <= masked_word;
                        23: if (decoded_checksum != header_checksum) begin
                            dec_state <= 0;
                            dec_error <= 1;
                        end
                        27: begin
                            expected_data_checksum <= decoded_checksum;
                            data_checksum <= 0;
                        end
                        default: ;
                    endcase
                    if (dec_index >= 28) data_checksum <= data_checksum ^ checksum_word;
                    if (dec_index == 539) begin
                        dec_state <= 0;
                        if ((data_checksum ^ checksum_word) == expected_data_checksum) dec_commit <= 1;
                        else dec_error <= 1;
                    end
                end
                default: dec_state <= 0;
            endcase
        end
    end
endmodule
