// SPDX-License-Identifier: GPL-3.0-or-later
// Lightweight scheduling regression with the real amiga_clk and sdram_ctrl.
// No controller state is forced or initialized by the test. The only generated
// simulation copy changes the legacy procedural tristate to an equivalent pad
// driver, exactly as the full-system runner already does. This fixture checks
// phase/address capture, not SDRAM read-data correctness or external IO timing.
`timescale 1ns/1ps
module sdram_phase_tb;
reg fast_clk=0, source_clk=0, reset=1;
integer phase_offset=0, half_index=0, clock_phase=0;
initial begin
 if(!$value$plusargs("phase_offset=%d",phase_offset)) phase_offset=0;
 if(phase_offset<0 || phase_offset>6 || phase_offset%2)
  $fatal(1,"phase_offset must select one of four coincident clock starts");
end
always #5 begin
 clock_phase=(half_index+phase_offset)%8;
 fast_clk=!(clock_phase%2);
 // Start on a genuine rising boundary, not part-way through a high level.
 // Each offset therefore has a complete first source-clock period.
 if(clock_phase==0) source_clk=1;
 else if(clock_phase==4) source_clk=0;
 half_index=half_index+1;
end
wire clk7_en,clk7n_en,c1,c3,cck;
wire [9:0] eclk;
amiga_clk clocks(.clk_28(source_clk),.clk7_en(clk7_en),.clk7n_en(clk7n_en),
 .c1(c1),.c3(c3),.cck(cck),.eclk(eclk),.reset_n(!reset));

// Continuously changing source-domain inputs deliberately exercise both
// address/data and request transitions at every clk_sys edge.
reg [24:1] chip_address=24'h123456;
always @(posedge source_clk)
 chip_address <= {chip_address[23:1],chip_address[24]^chip_address[23]^chip_address[22]^chip_address[17]};
wire [12:0] sd_addr;
wire [1:0] sd_ba,sd_dqm;
wire [15:0] sd_data;
wire sd_clk,sd_cs,sd_ras,sd_cas,sd_we,sd_cke;
sdram_ctrl dut(
 .sysclk(fast_clk),.c_7m(c1),.reset_n(!reset),.cache_rst(!reset),
 .cache_inhibit(1'b1),.cpu_cache_ctrl(4'd0),.dcache_sw_en(1'b0),
 .sd_addr(sd_addr),.sd_ba(sd_ba),.sd_data(sd_data),.sd_clk(sd_clk),.sd_cs(sd_cs),
 .sd_ras(sd_ras),.sd_cas(sd_cas),.sd_we(sd_we),.sd_cke(sd_cke),.sd_dqm(sd_dqm),
 .chipAddr(chip_address),.chipL(1'b0),.chipU(1'b0),.chipRW(chip_address[1]),
 .chipDMA(chip_address[2]),.chipWR(chip_address[16:1]),.chip32(1'b0),.chipWR2(16'd0),
 .cpuAddr(24'd0),.cpuCS(1'b0),.cpustate(2'd0),.cpuL(1'b1),.cpuU(1'b1),.cpuWR(16'd0));

wire [63:0] opportunities,chip_captures,verified_rows;
wire [31:0] reset_events;
classic_sdram_phase_monitor observer(
 .source_clk(source_clk),.fast_clk(fast_clk),.reset_async(reset),
 .sdram_state(dut.sdram_state),.p_act(dut.p_act),.chip_req(dut.chip_req),.row(dut.row),
 .held_row({dut.p_ba,dut.p_addr}),
 .sd_addr(sd_addr),.sd_ba(sd_ba),.ras_opportunities(opportunities),
 .chip_captures(chip_captures),.verified_rows(verified_rows),.reset_events(reset_events));

task half_steps(input integer count);
 begin repeat(count) begin @(fast_clk);#1;end end
endtask
integer widths[0:8];
integer cases=0;
reg [63:0] before_release;
initial begin
 widths[0]=1;widths[1]=2;widths[2]=3;widths[3]=7;widths[4]=8;
 widths[5]=15;widths[6]=16;widths[7]=31;widths[8]=64;
 half_steps(64);reset=0;half_steps(4096);
 for(integer offset=0;offset<32;offset=offset+1)begin
  for(integer width_index=0;width_index<9;width_index=width_index+1)begin
   while(half_index%32)half_steps(1);
   half_steps(offset);reset=1;half_steps(widths[width_index]);reset=0;
   before_release=opportunities;
   half_steps(2048);
   if(opportunities-before_release<16)
    $fatal(1,"No sustained post-reset capture coverage: offset=%0d width=%0d",offset,widths[width_index]);
   cases=cases+1;
  end
 end
 // Drain the observer's one-cycle row comparison before final accounting.
 half_steps(4);
 $display("PASS SDRAM phase reset sweep: clock start=%0d, %0d reset cases, %0d opportunities, %0d chip captures",
          phase_offset,cases,opportunities,chip_captures);
 $finish;
end
initial begin #10000000;$fatal(1,"SDRAM phase reset sweep timed out");end
endmodule
