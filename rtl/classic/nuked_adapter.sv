// SPDX-License-Identifier: GPL-2.0-or-later
// Amiga Classic pin adapter for Nuked-MD's independent MC68000 implementation.
// The CPU and its microcode remain unmodified in classic/nuked/.
module classic_nuked_adapter (
    input  wire        clk_fast,
    input  wire        clk_7,
    input  wire        clk_7_next,
    input  wire        reset_n,
    input  wire        dtack_n,
    input  wire [2:0]  ipl_n,
    input  wire [15:0] data_in,
    output wire [23:1] address,
    output wire [15:0] data_out,
    output wire        as_n,
    output wire        uds_n,
    output wire        lds_n,
    output wire        rw,
    output wire        reset_out_n,
    output wire [2:0]  fc,
    output wire        e_clk,
    output wire        halt_n
);
    // clk_fast must run continuously. clk_7 is a level, not a phase enable.
    // The pinned MiSTer implementation uses CLK_n as the value that CLK will
    // have immediately after the next clk_fast edge. It is NOT inverted CLK.
    // Keep clock generation outside this adapter, aligned to the Amiga bus.
    wire [22:0] address_raw;
    wire [2:0]  fc_raw;
    wire as_raw, uds_raw, lds_raw, rw_raw;
    wire data_z, address_z, fc_z, rw_z, strobes_z;
    wire reset_pull, halt_pull;

    // Model the physical open-collector reset and halt pins. External reset
    // asserts both pins; a RESET instruction asserts RESET without HALT.
    wire reset_pin_n = reset_n & ~reset_pull;
    assign halt_n = reset_n & ~halt_pull;
    assign reset_out_n = ~reset_pull;

    // The CPU's *_z outputs describe undriven pins, not HDL tristates. Match
    // pulled-up bus control pins and feed back the CPU's driven data bus.
    assign address = address_z ? 23'h7fffff : address_raw;
    assign fc      = fc_raw | {3{fc_z}};
    assign as_n    = as_raw  | strobes_z;
    assign uds_n   = uds_raw | strobes_z;
    assign lds_n   = lds_raw | strobes_z;
    assign rw      = rw_raw | rw_z;
    wire [15:0] data_pins = data_z ? data_in : data_out;

    m68kcpu cpu (
        .MCLK       (clk_fast),
        .CLK        (clk_7),
        .CLK_n      (clk_7_next),
        // As in the existing FX68K path, only interrupt acknowledge cycles
        // use the CPU's VPA input. minimig_m68k_bridge handles CIA E/VMA
        // timing and real Amiga DMA/Blitter waits through DTACK.
        .VPA        (~&fc),
        .BR         (1'b1),
        .BGACK      (1'b1),
        .DTACK      (dtack_n),
        .IPL        (ipl_n),
        .BERR       (1'b1),
        .RESET_i    (reset_pin_n),
        .RESET_pull (reset_pull),
        .HALT_i     (halt_n),
        .HALT_pull  (halt_pull),
        .DATA_i     (data_pins),
        .DATA_o     (data_out),
        .DATA_z     (data_z),
        .E_CLK      (e_clk),
        .BG         (),
        .FC         (fc_raw),
        .FC_z       (fc_z),
        .RW         (rw_raw),
        .RW_z       (rw_z),
        .ADDRESS    (address_raw),
        .ADDRESS_z  (address_z),
        .AS         (as_raw),
        .LDS        (lds_raw),
        .UDS        (uds_raw),
        .strobe_z   (strobes_z)
    );
endmodule
