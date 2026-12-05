`timescale 1ns/1ps
module host_tb;
 reg clk=0;always #5 clk=~clk;
 reg reset=1,request=0,download=0,wr=0;
 reg [127:0] status=0;
 reg [15:0] index=1;
 reg [26:0] addr=0;
 reg [7:0] data=0;
 wire wait_hps,req,ena,stb,loaded,err;
 wire [15:0] din;
 wire [127:0] applied;
 reg wait_mem=0;
 integer ack_delay=0;
 reg [7:0] command;
 integer n=0,writes=0;
 reg [23:0] address;
 reg [15:0] word_data;
 reg [5:0] configured_chipset=0;
 integer config_writes=0;
 reg held=0;
 reg [15:0] rom_f8[0:262143],rom_e0[0:262143];
 function automatic [7:0] pattern(input integer a);
  pattern=a[7:0]^{6'd0,a[18],a[9]};
 endfunction
 classic_host dut(.clk(clk),.reset(reset),.reset_request(request),.status(status),
  .hdd_present(2'b00),.ioctl_download(download),.ioctl_wr(wr),.ioctl_index(index),
  .ioctl_addr(addr),.ioctl_dout(data),.ioctl_wait(wait_hps),.bus_req(req),.bus_grant(req),
  .io_ena(ena),.io_strobe(stb),.io_din(din),.io_wait(wait_mem),
  .rom_loaded(loaded),.rom_error(err),.applied_status(applied),.rtc_enable(),.menu_mask());
 always @(posedge clk) begin
  if(!ena) n<=0;
  if(wait_mem&&!ena&&!reset)$fatal(1,"F0 ENA dropped before memory acknowledgement");
  if(loaded&&wait_mem)$fatal(1,"ROM released before final memory acknowledgement");
  if(ena&&stb) begin
   n<=n+1;
   if(n==0) command<=din[7:0];
   else if(command==8'hf1 && n==1) held<=|din[2:1];
   else if(command==8'hf3 && n==1) begin
    configured_chipset<=din[5:0];config_writes<=config_writes+1;
   end
   else if(command==8'hf0) begin
    case(n)
     1:address[7:0]<=din[7:0];2:address[15:8]<=din[7:0];3:address[23:16]<=din[7:0];
     5:word_data[15:8]<=din[7:0];
     6:begin
      if(!held) $fatal(1,"ROM write without halt/reset");
      if(address>=24'hf80000)rom_f8[(address-24'hf80000)>>1]<={word_data[15:8],din[7:0]};
      else if(address>=24'he00000 && address<24'he80000)rom_e0[(address-24'he00000)>>1]<={word_data[15:8],din[7:0]};
      else $fatal(1,"ROM wrote outside its windows: %h",address);
      writes<=writes+1;wait_mem<=1;ack_delay<=7+(writes%9);
     end
    endcase
   end
  end
  if(ack_delay>0) begin ack_delay<=ack_delay-1;if(ack_delay==1)wait_mem<=0;end
  // A system reset abandons the current memory transaction, not the ROM
  // contents. The real parser also clears IO_WAIT when IO_ENA falls.
  if(reset) begin n<=0;wait_mem<=0;ack_delay<=0;end
 end
 task tick(input integer count);repeat(count)@(negedge clk);endtask
 task send_byte(input integer a);
  begin
   while(wait_hps)tick(1);
   addr=a;data=pattern(a);wr=1;tick(1);wr=0;tick(1);
  end
 endtask
 task raw_byte(input integer a);
  begin addr=a;data=pattern(a);wr=1;tick(1);wr=0;tick(1);end
 endtask
 task check_image(input integer size);
  integer w,source;
  reg [15:0] expected;
  begin
   for(w=0;w<262144;w=w+1)begin
    source=(w*2)%size;expected={pattern(source),pattern(source+1)};
    if(rom_f8[w]!==expected)$fatal(1,"F8/FC mapping size=%0d word=%0d got=%04x expected=%04x",size,w,rom_f8[w],expected);
    if(w<size/2 && rom_e0[w]!==expected)$fatal(1,"E0 alias size=%0d word=%0d got=%04x expected=%04x",size,w,rom_e0[w],expected);
   end
  end
 endtask
 integer i,before_writes,before_config;
 initial begin
  tick(5);reset=0;tick(1000);
  if(!held||loaded)$fatal(1,"initial guest hold missing");
  download=1;tick(2);
  while(wait_hps)tick(1);
  // Several strobes already in flight arrive after backpressure asserts.
  for(i=0;i<8;i=i+1)raw_byte(i);
  for(i=8;i<262144;i=i+1)send_byte(i);
  // Main may close the download while buffered data is still being written.
  download=0;while(dut.downloading)tick(1);tick(1000);
  if(!loaded||err||held||writes!=393216)$fatal(1,"256K ROM completion/writes %d",writes);
  check_image(262144);
  // PLL unlock and the platform reset button reach the reset input, unlike
  // menu Apply. Retained SDRAM must boot again without a second ROM upload.
  before_writes=writes;before_config=config_writes;status[3]=1;
  reset=1;tick(8);reset=0;tick(1000);
  if(!loaded||err||held||writes!=before_writes)
   $fatal(1,"system reset lost a completed ROM or did not release CPU");
  if(!applied[3]||configured_chipset!==6'd2||config_writes!=before_config+1)
   $fatal(1,"system reset did not reapply NTSC configuration");
  check_image(262144);
  // Starting a replacement on the reset edge must invalidate the old image
  // even though the normal start-of-download branch cannot run that cycle.
  download=1;reset=1;tick(8);reset=0;tick(1000);
  if(loaded||!err||!held||wait_hps)
   $fatal(1,"reset/download overlap preserved a stale ROM or wedged HPS");
  for(i=0;i<8;i=i+1)raw_byte(i);
  tick(1000);
  if(writes!=before_writes||loaded||!held)
   $fatal(1,"aborted download resumed writing after system reset");
  download=0;tick(5);
  // A new complete transfer after file-end must recover normally.
  before_writes=writes;
  download=1;tick(2);
  for(i=0;i<524288;i=i+1)send_byte(i);
  download=0;while(dut.downloading)tick(1);tick(1000);
  if(!loaded||err||held||writes-before_writes!=655360)$fatal(1,"512K ROM completion/writes %d",writes-before_writes);
  check_image(524288);
  // Applying a profile resets the guest but preserves a valid loaded ROM.
  status[2:1]=1;request=1;tick(2);request=0;tick(1000);
  if(!loaded||held||applied[2:1]!=1)$fatal(1,"reset/apply lost ROM or profile");
  // An unrelated generic upload must not block HPS or alter the active ROM.
  before_writes=writes;index=99;download=1;tick(2);
  if(wait_hps)$fatal(1,"unknown download index stalled HPS");
  for(i=0;i<4;i=i+1)raw_byte(i);
  reset=1;tick(8);reset=0;tick(1000);
  if(!loaded||err||held||wait_hps)
   $fatal(1,"system reset during unrelated upload lost the valid ROM");
  download=0;tick(1000);index=1;
  if(!loaded||held||writes!=before_writes)$fatal(1,"unknown download altered guest ROM");
  // Interrupt a replacement with an outstanding mirrored memory write.
  // Discard the remainder until file-end; it is no longer a valid image.
  download=1;tick(2);send_byte(0);send_byte(1);
  while(!wait_mem)tick(1);
  reset=1;tick(8);reset=0;tick(1000);before_writes=writes;
  if(loaded||!err||!held||wait_hps)
   $fatal(1,"reset during ROM upload released CPU or wedged HPS");
  for(i=2;i<10;i=i+1)raw_byte(i);
  tick(1000);
  if(writes!=before_writes||loaded||!held)
   $fatal(1,"reset during upload did not discard buffered/tail bytes");
  download=0;tick(5);
  // A truncated replacement must never release the old/partly changed ROM.
  download=1;tick(2);send_byte(0);send_byte(1);
  download=0;while(dut.downloading)tick(1);tick(1000);
  if(loaded||!err||!held)$fatal(1,"truncated ROM incorrectly booted");
  reset=1;tick(8);reset=0;tick(1000);
  if(loaded||!err||!held)$fatal(1,"system reset accepted a previously invalid ROM");
  // A sender exceeding the bounded in-flight allowance fails safely.
  download=1;tick(2);for(i=0;i<32;i=i+1)raw_byte(i);
  download=0;while(dut.downloading)tick(1);tick(1000);
  if(loaded||!err||!held)$fatal(1,"FIFO overflow incorrectly booted");
  download=1;tick(2);send_byte(0);send_byte(2);send_byte(3);
  download=0;while(dut.downloading)tick(1);tick(1000);
  if(loaded||!err||!held)$fatal(1,"non-contiguous ROM incorrectly booted");
  $display("PASS generic host: full 256K/512K maps, in-flight FIFO, delayed final ack, reset retention/release/config, interrupted upload recovery, reset/apply, unknown index, overflow and malformed ROM hold");
  $finish;
 end
 initial begin #2000000000;$fatal(1,"host timeout state %d",dut.state);end
endmodule
