// SPDX-License-Identifier: GPL-3.0-or-later
// Passive evidence for the narrow clk_sys -> ram1.sd_addr/sd_ba relationship.
// It neither changes the DUT nor grants extra time to p_addr/p_ba or control.
// Source/fast clocks are observed, not reconstructed from a test counter.
`timescale 1ns/1ps
module classic_sdram_phase_monitor (
 input source_clk,
 input fast_clk,
 input reset_async,
 input [3:0] sdram_state,
 input p_act,
 input chip_req,
 input [14:0] row,
 input [14:0] held_row,
 input [12:0] sd_addr,
 input [1:0] sd_ba,
 output reg [63:0] ras_opportunities=0,
 output reg [63:0] chip_captures=0,
 output reg [63:0] verified_rows=0,
 output reg [31:0] reset_events=0
);
reg [63:0] fast_edges=0, last_source_edge=0, source_edges=0;
reg source_seen=0;
reg reset_sampled=0;
reg pending_row=0;
reg [14:0] captured_row;

// Both always blocks read the pre-NBA fast counter. At a coincident source
// and fast edge, last_source_edge records that edge's index. At the following
// fast edges, subtraction is therefore exactly 1, 2, 3, ... . No #delay,
// assertion sampling region, simulator evaluation ordering, or force is used.
always @(posedge source_clk) begin
 if(source_seen && fast_edges-last_source_edge != 4)
  $fatal(1,"SDRAM phase: source/fast clocks are not at the required 1:4 ratio");
 last_source_edge <= fast_edges;
 source_edges <= source_edges+1;
 source_seen <= 1;
end
always @(posedge fast_clk) begin
 fast_edges <= fast_edges+1;
 // Sampling also accounts for reset already high when simulation starts.
 // Very short asynchronous pulses are exercised by the directed sweep but
 // need not span a fast edge; this counter counts sampled assertions only.
 if(reset_async && !reset_sampled) reset_events <= reset_events+1;
 reset_sampled <= reset_async;
 if(!p_act && row !== held_row)
  $fatal(1,"SDRAM phase: live row bypasses p_act outside its capture window");
 // The DUT updated sd_addr/sd_ba by NBA on the previous edge. Checking here
 // sees that captured value before either DUT or observer updates again.
 if(pending_row) begin
  if({sd_ba,sd_addr} !== captured_row)
   $fatal(1,"SDRAM phase: registered address did not capture the observed row");
  verified_rows <= verified_rows+1;
 end
 pending_row <= p_act;
 captured_row <= row;
 if(p_act) begin
  if(!source_seen || fast_edges-last_source_edge != 2 || sdram_state !== 4'd0)
   $fatal(1,"SDRAM phase: live row capture outside second fast edge/state0 (age=%0d state=%0d reset=%0d)",
          fast_edges-last_source_edge,sdram_state,reset_async);
  ras_opportunities <= ras_opportunities+1;
  if(chip_req) chip_captures <= chip_captures+1;
 end
end

// Reset is deliberately NOT a disable condition: assertion, release and
// controller initialization must obey the same capture rule. A zero-activity
// run cannot claim that the monitor proved anything.
final begin
 // A test may finish immediately after an active capture. Simulation is
 // settled at final(), so verify that last row here instead of omitting it.
 if(pending_row && {sd_ba,sd_addr} !== captured_row)
  $fatal(1,"SDRAM phase: final registered address did not capture the observed row");
 if(verified_rows+(pending_row ? 64'd1 : 64'd0) != ras_opportunities)
  $fatal(1,"SDRAM phase: an active capture was not checked");
 if(ras_opportunities<16 || verified_rows<16 || chip_captures==0 || reset_events==0)
  $fatal(1,"SDRAM phase: insufficient capture/reset coverage");
 $display("PASS SDRAM phase monitor: %0d RAS opportunities, %0d chip captures, %0d registered rows, %0d sampled resets; live capture exactly 2 fast edges after source",
          ras_opportunities,chip_captures,verified_rows+(pending_row ? 64'd1 : 64'd0),reset_events);
end
endmodule
