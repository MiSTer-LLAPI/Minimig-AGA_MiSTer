// SPDX-License-Identifier: GPL-3.0-or-later
// Generic hps_io Kickstart/configuration supervisor. The guest CPU remains
// halted until a complete raw 256K/512K ROM has reached Amiga memory.
module classic_host(
 input clk, reset, reset_request,
 input [127:0] status,
 input [1:0] hdd_present,
 input ioctl_download, ioctl_wr,
 input [15:0] ioctl_index,
 input [26:0] ioctl_addr,
 input [7:0] ioctl_dout,
 output ioctl_wait,
 output reg bus_req=0,
 input bus_grant,
 output reg io_ena=0, io_strobe=0,
 output reg [15:0] io_din=0,
 input io_wait,
 output reg rom_loaded=0,
 output reg rom_error=0,
 output reg [127:0] applied_status=0,
 output rtc_enable,
 output [15:0] menu_mask
);
 wire [5:0] chipset,ide;
 wire [7:0] memory;
 wire [4:0] floppy;
 wire [3:0] joystick;
 wire [11:0] video;
 wire [1:0] audio_mix;
 wire [127:0] normalized_status;
 classic_profile profile(.status(applied_status),.hdd_present(hdd_present),
  .chipset(chipset),.memory(memory),.ide(ide),.floppy(floppy),
  .joystick(joystick),.video(video),.audio_mix(audio_mix),
  .rtc_enable(rtc_enable),.menu_mask());
 classic_profile preview(.status(status),.hdd_present(hdd_present),
  .chipset(),.memory(),.ide(),.floppy(),.joystick(),.video(),
  .audio_mix(),.rtc_enable(),.menu_mask(menu_mask),.normalized_status(normalized_status));
 localparam IDLE=0,CONFIG=1,WORD=2,WAIT_WORD=3,FINISH=4;
 reg [2:0] state=CONFIG;
 reg [5:0] step=0;
 reg gap=0;
 reg old_download=0,old_reset=0;
 reg [1:0] old_hdd=0;
 reg pending_reset=0;
 reg downloading=0;
 reg valid_download=0;
 reg discard_download=0;
 reg [26:0] count=0;
 reg [7:0] hi_byte=0;
 reg [15:0] word_data=0;
 reg [23:0] word_addr=0;
 reg [23:0] word_alias=0;
 reg [1:0] copy=0;
 reg pair_pending=0;
 reg [7:0] settle=0;
 reg release_cpu=0;
 wire kick = ioctl_index==0 || ioctl_index==1;
 wire start_kick = ioctl_download && !old_download && kick;
 // HPS may have byte strobes already in flight when IOCTL_WAIT rises. Keep
 // four spare slots beyond the backpressure threshold instead of discarding
 // those bytes. Addresses travel with the data; aliases are fixed per word.
 reg [26:0] fifo_addr [0:7];
 reg [7:0] fifo_data [0:7];
 reg [2:0] fifo_read=0, fifo_write=0;
 reg [3:0] fifo_count=0;
 wire fifo_push = ioctl_download && ioctl_wr && kick && !discard_download && (downloading || start_kick);
 wire fifo_pop = state==IDLE && downloading && !pending_reset &&
                 !pair_pending && fifo_count!=0 && !start_kick;
 wire fifo_room = fifo_count<8 || fifo_pop;
 wire fifo_overflow = fifo_push && !fifo_room && !start_kick;
 // Backpressure also stays asserted through every mirrored write and its
 // final memory acknowledgement. Unknown download indices remain unblocked.
 // A reset aborts an active upload. Let Main drain that file without
 // accepting its remaining bytes; only a new file-start may replace ROM.
 assign ioctl_wait = ioctl_download && kick && !discard_download && (!valid_download || !downloading || pending_reset ||
                     state!=IDLE || pair_pending || fifo_count>=4 || io_wait);
 always @(posedge clk) begin
  if(reset) begin fifo_read<=0;fifo_write<=0;fifo_count<=0;end
  else if(start_kick) begin
   fifo_read<=0;fifo_write<=fifo_push ? 1 : 0;fifo_count<=fifo_push ? 1 : 0;
   if(fifo_push) begin fifo_addr[0]<=ioctl_addr;fifo_data[0]<=ioctl_dout;end
  end else begin
   if(fifo_push && fifo_room) begin
    fifo_addr[fifo_write]<=ioctl_addr;fifo_data[fifo_write]<=ioctl_dout;
    fifo_write<=fifo_write+1'b1;
   end
   if(fifo_pop) fifo_read<=fifo_read+1'b1;
   case({fifo_push && fifo_room,fifo_pop})
    2'b10:fifo_count<=fifo_count+1'b1;
    2'b01:fifo_count<=fifo_count-1'b1;
    default:;
   endcase
  end
 end
 function automatic [7:0] cfg_cmd(input [5:0] n);
  case(n)
   0:cfg_cmd=8'hf1; 1:cfg_cmd=8'hf3; 2:cfg_cmd=8'hf4;
   3:cfg_cmd=8'hf5; 4:cfg_cmd=8'hf6; 5:cfg_cmd=8'hf7;
   6:cfg_cmd=8'hf8; 7:cfg_cmd=8'hf9; 8:cfg_cmd=8'hf2;
   9:cfg_cmd=8'hfa; 10:cfg_cmd=8'hfb; 11:cfg_cmd=8'hfc;
   12:cfg_cmd=8'hf1; default:cfg_cmd=8'hf1;
  endcase
 endfunction
 function automatic [15:0] cfg_data(input [5:0] n);
  case(n)
   0:cfg_data=7; // halt+CPU reset+chipset reset
   1:cfg_data={10'd0,chipset}; 2:cfg_data=0;
   3:cfg_data={8'd0,memory}; 4:cfg_data={4'd0,video};
   5:cfg_data={11'd0,floppy}; 6:cfg_data={10'd0,ide};
   7:cfg_data={12'd0,joystick}; 8:cfg_data={14'd0,audio_mix};
   9,10,11:cfg_data=0; // virtual floppies; USER is for controllers
   12:cfg_data=6; // allow chipset reset timer to run; CPU remains held
   default:cfg_data=release_cpu ? 0 : 6;
  endcase
 endfunction
 always @(posedge clk) begin
  io_strobe<=0;
  old_download<=ioctl_download;
  old_reset<=reset_request;
  old_hdd<=hdd_present;
  if(reset_request && !old_reset) pending_reset<=1;
  if(hdd_present!=old_hdd) pending_reset<=1;
  if(reset) begin
   state<=CONFIG;step<=0;gap<=0;settle<=0;
   bus_req<=1;io_ena<=0;
   // Platform reset / PLL relock reinitialises the SDRAM controller, not
   // its contents. A completed ROM survives and may be released only after
   // CONFIG reapplies the profile. FPGA power-up still starts with no ROM.
   // A concurrent/unfinished replacement is invalid even if reset wins
   // over the normal file-start branch on the same clock edge.
   if(downloading || (ioctl_download && kick)) begin
    rom_loaded<=0;rom_error<=1;release_cpu<=0;
   end else release_cpu<=rom_loaded;
   discard_download<=ioctl_download && (discard_download || downloading || kick);
   applied_status<=normalized_status;downloading<=0;valid_download<=0;
   pending_reset<=0;pair_pending<=0;count<=0;
  end else begin
   if(!ioctl_download) discard_download<=0;
   if(ioctl_download && !old_download) begin
    valid_download<=kick;
    if(kick) begin
     downloading<=1;count<=fifo_push ? 1 : 0;rom_loaded<=0;
     rom_error<=fifo_push && ioctl_addr!=0;
     pending_reset<=1;release_cpu<=0;
    end
   end
   if(fifo_push && !start_kick) begin
    if(ioctl_addr!=count || count>=27'h80000 || fifo_overflow) rom_error<=1;
    count<=count+1'b1;
   end
   case(state)
    IDLE: begin
     io_ena<=0;
     if(pending_reset) begin
      bus_req<=1;
      if(bus_grant) begin
       applied_status<=normalized_status;pending_reset<=0;
       state<=CONFIG;step<=0;gap<=0;settle<=0;
       release_cpu<=rom_loaded && !downloading && !start_kick;
      end
     end else if(pair_pending) begin
      bus_req<=1;
      if(bus_grant) begin state<=WORD;step<=0;gap<=0;end
     end else if(fifo_pop) begin
      if(!fifo_addr[fifo_read][0]) hi_byte<=fifo_data[fifo_read];
      else begin
       word_data<={hi_byte,fifo_data[fifo_read]};
       word_addr<=24'hf80000+{5'd0,fifo_addr[fifo_read][18:1],1'b0};
       word_alias<=24'he00000+{5'd0,fifo_addr[fifo_read][18:1],1'b0};
       copy<=0;pair_pending<=1;bus_req<=1;
      end
     end else if(downloading && !ioctl_download && fifo_count==0) begin
      downloading<=0;valid_download<=0;
      if(!rom_error && (count==27'h40000 || count==27'h80000)) begin
       rom_loaded<=1;release_cpu<=1;pending_reset<=1;
      end else rom_error<=1;
      bus_req<=0;
     end else bus_req<=0;
    end
    CONFIG: if(bus_grant) begin
     bus_req<=1;
     // Each command has a low ENA gap so userio starts a fresh packet.
     if(step==42) begin
      io_ena<=0;
      if(settle==255) begin state<=IDLE;bus_req<=0;end
      else settle<=settle+1'b1;
     end else if(!gap) begin
      case(step % 3)
       0:begin io_ena<=1;io_din<={8'd0,cfg_cmd(step/3)};io_strobe<=1;end
       1:begin io_din<=cfg_data(step/3);io_strobe<=1;end
       2:io_ena<=0;
      endcase
      step<=step+1'b1;gap<=1;
     end else gap<=0;
    end
    WORD: if(bus_grant) begin
     if(!gap) begin
      io_ena<=1;io_strobe<=1;
      case(step)
       0:io_din<=16'h00f0;
       1:io_din<={8'd0,word_addr[7:0]};
       2:io_din<={8'd0,word_addr[15:8]};
       3:io_din<={8'd0,word_addr[23:16]};
       4:io_din<=0;
       5:io_din<={8'd0,word_data[15:8]};
       6:begin io_din<={8'd0,word_data[7:0]};state<=WAIT_WORD;settle<=0;end
      endcase
      step<=step+1'b1;gap<=1;
     end else gap<=0;
    end
    WAIT_WORD: begin
     // Allow registered IO_WAIT to assert before testing completion.
     if(settle<4) settle<=settle+1'b1;
     else if(!io_wait) begin io_ena<=0;state<=FINISH;end
    end
    FINISH: begin
     // 256K ROMs are mirrored into the upper half. 512K ROMs overwrite
     // that half when their second half arrives; E0 is the legacy alias.
     if(copy==0 && !word_addr[18]) begin
      word_addr[18]<=1;copy<=1;state<=WORD;step<=0;gap<=1;
     end else if(copy!=2) begin
      word_addr<=word_alias;
      copy<=2;state<=WORD;step<=0;gap<=1;
     end else begin pair_pending<=0;state<=IDLE;bus_req<=0;end
    end
    default:state<=IDLE;
   endcase
  end
 end
endmodule
