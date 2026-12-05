// SPDX-License-Identifier: GPL-3.0-or-later
// Two complete Agnus instances receive the same real custom-register writes.
// The reference retains the upstream pointer/address read mux. The candidate
// uses the Classic DMA read port. Grants come from real Agnus arbitration;
// neither ack_blt nor enaptr nor the FSM/pointer banks are forced or assumed.
`timescale 1ns/1ps
module blitter_address_tb;
reg clk=0;
always #5 clk=~clk;
reg reset=1, aen=0, rd=0, hwr=0, lwr=0, bls=0;
reg [15:0] cpu_data=0;
reg [8:1] address_in=8'hff;
wire clk7_en, clk7n_en, c1, c3, cck;
wire [9:0] eclk;
amiga_clk clocks(.clk_28(clk),.clk7_en(clk7_en),.clk7n_en(clk7n_en),
 .c1(c1),.c3(c3),.cck(cck),.eclk(eclk),.reset_n(!reset));

wire [20:1] address, reference_address;
wire [8:1] reg_address, reference_reg_address;
wire [15:0] data_out, reference_data_out;
wire cpu_custom, reference_cpu_custom, dbr, reference_dbr, dbwe, reference_dbwe;
wire int3, reference_int3;
// Deterministic memory response. Each instance uses its own actual selected
// DMA address; the monitor rejects a mismatch before accepting a transfer.
wire [15:0] memory_data=address[16:1]^16'ha55a;
wire [15:0] reference_memory_data=reference_address[16:1]^16'ha55a;
wire [15:0] data_in=dbr ? (dbwe ? 16'd0 : memory_data) : cpu_data;
wire [15:0] reference_data_in=reference_dbr ? (reference_dbwe ? 16'd0 : reference_memory_data) : cpu_data;
agnus dut(
 .clk(clk),.clk7_en(clk7_en),.cck(cck),.reset(reset),.aen(aen),.rd(rd),.hwr(hwr),.lwr(lwr),
 .data_in(data_in),.data_out(data_out),.address_in(address_in),.address_out(address),
 .reg_address_out(reg_address),.cpu_custom(cpu_custom),.dbr(dbr),.dbwe(dbwe),.int3(int3),
 .audio_dmal(4'd0),.audio_dmas(4'd0),.disk_dmal(1'b0),.disk_dmas(1'b0),.bls(bls),
 .ntsc(1'b0),.a1k(1'b0),.ecs(1'b1),.aga(1'b0),.floppy_speed(1'b0));
agnus_address_reference reference(
 .clk(clk),.clk7_en(clk7_en),.cck(cck),.reset(reset),.aen(aen),.rd(rd),.hwr(hwr),.lwr(lwr),
 .data_in(reference_data_in),.data_out(reference_data_out),.address_in(address_in),.address_out(reference_address),
 .reg_address_out(reference_reg_address),.cpu_custom(reference_cpu_custom),.dbr(reference_dbr),.dbwe(reference_dbwe),.int3(reference_int3),
 .audio_dmal(4'd0),.audio_dmas(4'd0),.disk_dmal(1'b0),.disk_dmas(1'b0),.bls(bls),
 .ntsc(1'b0),.a1k(1'b0),.ecs(1'b1),.aga(1'b0),.floppy_speed(1'b0));

integer consumed[0:31], visited[0:31], stalled[0:31], reset_seen[0:31];
integer transfers=0, writes=0, checks=0, address_separation=0;
integer i;
reg monitor=0;

always @(posedge clk) if(monitor && clk7_en) begin
 visited[dut.bl1.blt_state]=visited[dut.bl1.blt_state]+1;
 if(!dut.bl1.enable) stalled[dut.bl1.blt_state]=stalled[dut.bl1.blt_state]+1;
 if(reset) reset_seen[dut.bl1.blt_state]=reset_seen[dut.bl1.blt_state]+1;
 if({dbr,dbwe,cpu_custom,reg_address,int3,dut.ack_blt} !==
    {reference_dbr,reference_dbwe,reference_cpu_custom,reference_reg_address,reference_int3,reference.ack_blt})
   $fatal(1,"Agnus arbitration/register path diverged");
 if(dut.bl1.blt_state !== reference.bl1.blt_state || data_out !== reference_data_out)
   $fatal(1,"Blitter control/data diverged");
 if(dut.ack_blt) begin
   // This is an assertion about the real FSM + priority logic, not an input
   // assumption or a comparison performed only after enaptr was made true.
   if(dut.bl1.enaptr !== 1'b1) $fatal(1,"DMA grant without enaptr in real state %0d",dut.bl1.blt_state);
   if(address !== reference_address || ^address === 1'bx)
     $fatal(1,"Consumed DMA address differs/unknown: state=%0d new=%h original=%h",dut.bl1.blt_state,address,reference_address);
   consumed[dut.bl1.blt_state]=consumed[dut.bl1.blt_state]+1;
   transfers=transfers+1;
 end
 if(!dut.ack_blt && ^dut.bl1.ptrsel !== 1'bx &&
    ^dut.bl1.address_generator_1.bltptr_sel !== 1'bx &&
    dut.bl1.ptrsel != dut.bl1.address_generator_1.bltptr_sel &&
    dut.bl1.address_out !== reference.bl1.address_out) address_separation=address_separation+1;
 // The arithmetic/register write read port must retain its old behaviour,
 // including during CPU writes, line internal cycles, and stalled DMA.
 if(dut.bl1.address_generator_1.bltptr_sel !== reference.bl1.address_generator_1.bltptr_sel ||
    dut.bl1.address_generator_1.bltptr_out !== reference.bl1.address_generator_1.bltptr_out ||
    dut.bl1.address_generator_1.newptr !== reference.bl1.address_generator_1.newptr ||
    dut.bl1.address_generator_1.sign_out !== reference.bl1.address_generator_1.sign_out)
   $fatal(1,"Pointer arithmetic/read mux changed");
 for(integer n=0;n<4;n=n+1) begin
   if(dut.bl1.address_generator_1.bltpth[n] !== reference.bl1.address_generator_1.bltpth[n] ||
      dut.bl1.address_generator_1.bltptl[n] !== reference.bl1.address_generator_1.bltptl[n] ||
      dut.bl1.address_generator_1.bltmod[n] !== reference.bl1.address_generator_1.bltmod[n])
     $fatal(1,"Pointer/modulo bank changed on channel %0d",n);
 end
 checks=checks+1;
end

task bus_cycles(input integer count);
 integer n;
 begin
  n=0;
  while(n<count) begin @(posedge clk);if(clk7_en)n=n+1;end
  @(negedge clk);
 end
endtask

task write_reg(input [8:0] byte_address,input [15:0] value);
 integer timeout;
 begin
  @(negedge clk);aen=1;hwr=1;lwr=1;address_in=byte_address[8:1];cpu_data=value;
  timeout=0;
  begin: accepted
   forever begin
    @(posedge clk);
    if(clk7_en && cpu_custom)disable accepted;
    timeout=timeout+1;if(timeout>20000)$fatal(1,"CPU register write starved");
   end
  end
  @(negedge clk);aen=0;hwr=0;lwr=0;address_in=8'hff;cpu_data=0;writes=writes+1;
 end
endtask

task reset_system;
 begin
  @(negedge clk);reset=1;bls=0;aen=0;hwr=0;lwr=0;
  bus_cycles(6);reset=0;bus_cycles(6);
 end
endtask

task prepare(input [15:0] con0,input [15:0] con1);
 begin
  reset_system();
  write_reg('h040,con0);write_reg('h042,con1);
  write_reg('h044,16'hffff);write_reg('h046,16'hffff);
  write_reg('h070,16'h396c);write_reg('h072,16'ha55a);write_reg('h074,16'hc33c);
  // C, B, A, D: all pointer banks are written through the actual custom bus.
  write_reg('h048,16'h0011);write_reg('h04a,16'h1000);
  write_reg('h04c,16'h0012);write_reg('h04e,16'h2000);
  write_reg('h050,16'h0013);write_reg('h052,16'h8000);
  write_reg('h054,16'h0014);write_reg('h056,16'h4000);
  write_reg('h060,16'h0006);write_reg('h062,16'h0004);
  write_reg('h064,16'hfffc);write_reg('h066,16'h0008);
  if({dut.bl1.address_generator_1.bltpth[0],dut.bl1.address_generator_1.bltptl[0]}!==20'h88800 ||
     {dut.bl1.address_generator_1.bltpth[1],dut.bl1.address_generator_1.bltptl[1]}!==20'h91000 ||
     {dut.bl1.address_generator_1.bltpth[2],dut.bl1.address_generator_1.bltptl[2]}!==20'h9c000 ||
     {dut.bl1.address_generator_1.bltpth[3],dut.bl1.address_generator_1.bltptl[3]}!==20'ha2000)
    $fatal(1,"CPU pointer writes did not reach all four banks");
  write_reg('h096,16'h8240); // DMA master + blitter, normal CPU priority
 end
endtask

task wait_done;
 integer timeout;
 begin
  timeout=0;
  while(dut.bl1.busy || dut.bl1.blt_state!=0) begin
   bus_cycles(1);timeout=timeout+1;
   if(timeout>20000)$fatal(1,"Blitter did not finish: state=%0d",dut.bl1.blt_state);
  end
  bus_cycles(2);
 end
endtask

task wait_state(input [4:0] wanted);
 integer timeout;
 begin
  timeout=0;
  while(dut.bl1.blt_state!=wanted) begin
   @(negedge clk);timeout=timeout+1;
   if(timeout>20000)$fatal(1,"Did not reach blitter state %0d",wanted);
  end
 end
endtask

reg [4:0] dma_states[0:6];
initial begin
 for(i=0;i<32;i=i+1)begin consumed[i]=0;visited[i]=0;stalled[i]=0;reset_seen[i]=0;end
 dma_states[0]=9;dma_states[1]=11;dma_states[2]=10;dma_states[3]=8;
 dma_states[4]=4;dma_states[5]=27;dma_states[6]=24;
 bus_cycles(8);monitor=1;
 // Ordinary ascending/descending and fill, with every channel combination.
 for(integer mask=1;mask<16;mask=mask+1)begin
  prepare((mask<<8)|16'h00ca,mask[0]?16'h0002:16'h0010);
  write_reg('h058,(3<<6)|5);
  wait_done();
 end
 // Every line octant, both one-dot settings and both initial error signs.
 for(integer octant=0;octant<8;octant=octant+1)begin
  for(integer one_dot=0;one_dot<2;one_dot=one_dot+1)begin
   prepare(16'h0bca,16'h0001|(octant<<2)|(one_dot<<1)|(octant[0]<<6));
   write_reg('h058,(8<<6)|2);
   wait_done();
  end
 end
 // Real CPU-priority stalls. BLS reaches its limit, disabling enadma without
 // manufacturing a grant; a custom pointer write in that pause must still
 // use the original CPU register-selected read/write port.
 prepare(16'h0fca,16'h0000);write_reg('h058,(20<<6)|8);
 bls=1;bus_cycles(16);
 if(dut.bl1.enable!==0)$fatal(1,"CPU priority did not stall the real blitter");
 write_reg('h050,16'h000a);write_reg('h052,16'h7654);
 if({dut.bl1.address_generator_1.bltpth[2],dut.bl1.address_generator_1.bltptl[2]}!==20'h53b2a)
   $fatal(1,"Stalled CPU pointer write used the DMA read port");
 bus_cycles(8);bls=0;wait_done();
 // Assert reset from every DMA-consuming state reached by real programming.
 for(integer state_index=0;state_index<7;state_index=state_index+1)begin
  prepare(16'h0fca,state_index<5?16'h0000:16'h0001);
  write_reg('h058,(3<<6)|(state_index<5?5:2));
  wait_state(dma_states[state_index]);reset=1;bus_cycles(3);reset=0;bus_cycles(6);
  if(dut.bl1.blt_state!==0 || dut.ack_blt!==0)$fatal(1,"Reset did not quiesce blitter");
 end
 for(i=0;i<7;i=i+1)begin
  if(consumed[dma_states[i]]==0 || reset_seen[dma_states[i]]==0 || stalled[dma_states[i]]==0)
    $fatal(1,"Missing state coverage %0d: consumed=%0d reset=%0d stall=%0d",dma_states[i],consumed[dma_states[i]],reset_seen[dma_states[i]],stalled[dma_states[i]]);
  $display("State %0d: consumed=%0d reset=%0d stalled=%0d",dma_states[i],consumed[dma_states[i]],reset_seen[dma_states[i]],stalled[dma_states[i]]);
 end
 if(visited[25]==0 || visited[26]==0 || address_separation==0)$fatal(1,"Missing line/internal/read-port separation coverage");
 $display("PASS Classic blitter address equivalence: %0d real DMA grants, %0d CPU register writes, %0d control/bank checks, %0d non-consumed read-port differences",transfers,writes,checks,address_separation);
 $finish;
end
initial begin #20000000;$fatal(1,"Blitter address test timeout");end
endmodule
