// SPDX-License-Identifier: GPL-3.0-or-later
// Amiga Classic host services, all using unmodified Main MiSTer hps_io.
module classic_frontend(
 input clk_sys,clk50,reset,vblank,osd_active,
 inout [45:0] HPS_BUS,
 inout [21:0] gamma_bus,
 input [6:0] user_in,
 output [6:0] user_out,
 output [63:0] status,
 output [1:0] buttons,
 output forced_scandoubler,
 output [7:0] uart_mode,
 output [64:0] rtc,
 output [15:0] joy0,joy1,joy2,joy3,joya0,joya1,
 output [2:0] mouse_buttons,
 output [7:0] kbd_mouse_data,
 output [1:0] kbd_mouse_type,
 output kbd_mouse_level,
 output osd_request,
 output io_uio,io_fpga,io_strobe,
 output [15:0] io_din,
 input [15:0] fpga_dout,
 input io_wait,
 input [5:0] ide_req,
 input [15:0] ide_din,
 output [15:0] ide_dout,
 output [4:0] ide_addr,
 output ide_rd,ide_wr,
 output rom_loaded,rom_error,rtc_enable
);
 `include "rtl/classic/menu.vh"
 wire [127:0] selected_status,applied_status;
 assign status=selected_status[63:0];
 wire [15:0] menu_mask;
 reg [127:0] last_applied_status=0;
 reg settings_echo=0;
 always @(posedge clk_sys)begin
  settings_echo<=applied_status!=last_applied_status;
  last_applied_status<=applied_status;
 end
 reg old_rom_error=0,rom_error_pulse=0;
 always @(posedge clk_sys)begin
  old_rom_error<=rom_error;
  rom_error_pulse<=rom_error && !old_rom_error;
 end
 wire [31:0] usb0,usb1,usb2,usb3;
 assign joy2=usb2[15:0];assign joy3=usb3[15:0];
 wire caps_lock;
 wire [10:0] ps2_key;
 wire [24:0] ps2_mouse;
 wire [15:0] ps2_mouse_ext;
 wire [5:0] mounted,sd_rd,sd_wr,sd_ack;
 wire readonly;
 wire [63:0] image_size;
 wire [31:0] sd_lba [6];
 wire [5:0] sd_blk_cnt [6];
 wire [7:0] sd_buff_din [6];
 wire [13:0] sd_buff_addr_full;
 wire [8:0] sd_buff_addr=sd_buff_addr_full[8:0];
 wire [35:0] unused_ext;
 assign unused_ext[32]=1'b0;
 assign unused_ext[15:0]=16'd0;
 wire [7:0] sd_buff_dout;
 wire sd_buff_wr;
 wire ioctl_download,ioctl_wr,ioctl_wait;
 wire [15:0] ioctl_index;
 wire [26:0] ioctl_addr;
 wire [7:0] ioctl_dout;
 genvar b,f,h;
 generate
 for(b=0;b<6;b=b+1)begin:single_sector
  assign sd_blk_cnt[b]=0;
 end
 endgenerate
 hps_io #(.CONF_STR(CONF_STR),.CONF_STR_BRAM(0),.WIDE(0),.VDNUM(6)) host_io(
  .clk_sys(clk_sys),.HPS_BUS(HPS_BUS),
  .status(selected_status),.status_menumask(menu_mask),
  .joystick_0(usb0),.joystick_1(usb1),.joystick_2(usb2),.joystick_3(usb3),
  .joystick_l_analog_0(joya0),.joystick_l_analog_1(joya1),
  .ps2_key(ps2_key),.ps2_mouse(ps2_mouse),.ps2_mouse_ext(ps2_mouse_ext),
  .buttons(buttons),.forced_scandoubler(forced_scandoubler),
  .uart_mode(uart_mode),.RTC(rtc),.gamma_bus(gamma_bus),
  .img_mounted(mounted),.img_readonly(readonly),.img_size(image_size),
  .sd_lba(sd_lba),.sd_blk_cnt(sd_blk_cnt),.sd_rd(sd_rd),.sd_wr(sd_wr),.sd_ack(sd_ack),
  .sd_buff_addr(sd_buff_addr_full),.sd_buff_dout(sd_buff_dout),.sd_buff_wr(sd_buff_wr),.sd_buff_din(sd_buff_din),
  .ioctl_download(ioctl_download),.ioctl_index(ioctl_index),.ioctl_wr(ioctl_wr),
  .ioctl_addr(ioctl_addr),.ioctl_dout(ioctl_dout),.ioctl_wait(ioctl_wait),
  .status_in({applied_status[127:1],1'b0}),.status_set(settings_echo),.ioctl_upload_req(1'b0),.ioctl_din(8'd0),
  .info_req(rom_error_pulse),.info(8'd1),.EXT_BUS(unused_ext),
  .video_rotated(1'b0),.new_vmode(1'b0),.ioctl_upload_index(8'd0),
  .ps2_kbd_led_status({2'b00,caps_lock}),.ps2_kbd_led_use(3'b001),
  .ps2_kbd_clk_in(1'b1),.ps2_kbd_data_in(1'b1),.ps2_mouse_clk_in(1'b1),.ps2_mouse_data_in(1'b1)
 );
 wire [2:0] usb_mouse_buttons;
 wire reset_combo;
 classic_input_bridge input_bridge(
  .clk(clk_sys),.reset(reset),.ps2_key(ps2_key),.ps2_mouse(ps2_mouse),.ps2_mouse_ext(ps2_mouse_ext),
  .kbd_mouse_data(kbd_mouse_data),.kbd_mouse_type(kbd_mouse_type),.kbd_mouse_level(kbd_mouse_level),
  .mouse_buttons(usb_mouse_buttons),.caps_lock(caps_lock),.reset_combo(reset_combo),.queue_overflow()
 );
 classic_controllers controllers(
  .clk50(clk50),.clk_sys(clk_sys),.reset(reset),.vblank(vblank),.osd_active(osd_active),
  .mode(applied_status[13:12]),.joy_swap(applied_status[14]),
  .user_in(user_in),.user_out(user_out),.usbjoy0(usb0[15:0]),.usbjoy1(usb1[15:0]),
  .usbmousebuttons(usb_mouse_buttons),.joy0(joy0),.joy1(joy1),
  .mousebuttons(mouse_buttons),.osd_request(osd_request)
 );
 wire cfg_req,cfg_grant,cfg_ena,cfg_strobe;
 wire [15:0] cfg_din;
 wire adf_req,adf_grant,adf_ena,adf_strobe;
 wire [15:0] adf_din;
 reg [1:0] owner=0;
 // A transaction retains the bus until its requester drops req. This keeps
 // Kickstart/config changes from splitting Paula's stream or memory writes.
 always @(posedge clk_sys)begin
  if(reset)owner<=0;
  else case(owner)
   0:if(cfg_req)owner<=1;else if(adf_req)owner<=2;
   1:if(!cfg_req)owner<=0;
   2:if(!adf_req)owner<=0;
   default:owner<=0;
  endcase
 end
 assign cfg_grant=owner==1;
 assign adf_grant=owner==2;
 assign io_uio=cfg_grant && cfg_ena;
 assign io_fpga=adf_grant && adf_ena;
 assign io_strobe=(cfg_grant && cfg_strobe)||(adf_grant && adf_strobe);
 assign io_din=cfg_grant ? cfg_din : adf_din;
 wire [1:0] hdd_present;
 classic_host config_host(
  .clk(clk_sys),.reset(reset),.reset_request(selected_status[0]||reset_combo),
  .status(selected_status),.hdd_present(hdd_present),
  .ioctl_download(ioctl_download),.ioctl_wr(ioctl_wr),.ioctl_index(ioctl_index),
  .ioctl_addr(ioctl_addr),.ioctl_dout(ioctl_dout),.ioctl_wait(ioctl_wait),
  .bus_req(cfg_req),.bus_grant(cfg_grant),.io_ena(cfg_ena),.io_strobe(cfg_strobe),
  .io_din(cfg_din),.io_wait(io_wait),.rom_loaded(rom_loaded),.rom_error(rom_error),
  .applied_status(applied_status),.rtc_enable(rtc_enable),.menu_mask(menu_mask)
 );
 wire [31:0] adf_lba[4],hdf_lba[2];
 wire [7:0] adf_data[4],hdf_data[2];
 generate
 for(f=0;f<4;f=f+1)begin:floppy_slots
  assign sd_lba[f]=adf_lba[f];assign sd_buff_din[f]=adf_data[f];
 end
 for(h=0;h<2;h=h+1)begin:hardfile_slots
  assign sd_lba[h+4]=hdf_lba[h];assign sd_buff_din[h+4]=hdf_data[h];
 end
 endgenerate
 // Retain a final byte after ACK falls, but never accept the other media
 // class's buffer writes while its ACK is active.
 classic_adf floppies(
  .clk(clk_sys),.reset(reset),.img_mounted(mounted[3:0]),.img_readonly(readonly),.img_size(image_size),
  .sd_lba(adf_lba),.sd_rd(sd_rd[3:0]),.sd_wr(sd_wr[3:0]),.sd_ack(sd_ack[3:0]),
  .sd_buff_addr(sd_buff_addr),.sd_buff_dout(sd_buff_dout),
  .sd_buff_wr(sd_buff_wr && !(|sd_ack[5:4])),.sd_buff_din(adf_data),
  .bus_req(adf_req),.bus_grant(adf_grant),.io_fpga(adf_ena),.io_strobe(adf_strobe),.io_din(adf_din),
  .io_dout(fpga_dout),.io_wait(io_wait),.image_present(),.image_writable(),.error()
 );
 classic_ide_host hardfiles(
  .clk(clk_sys),.reset(reset),.ide_request(ide_req[2:0]),
  .ide_address(ide_addr),.ide_write(ide_wr),.ide_writedata(ide_dout),.ide_read(ide_rd),.ide_readdata(ide_din),
  .sd_lba(hdf_lba),.sd_rd(sd_rd[5:4]),.sd_wr(sd_wr[5:4]),.sd_ack(sd_ack[5:4]),
  .sd_buff_addr(sd_buff_addr),.sd_buff_dout(sd_buff_dout),
  .sd_buff_wr(sd_buff_wr && !(|sd_ack[3:0])),.sd_buff_din(hdf_data),
  .img_mounted(mounted[5:4]),.img_readonly(readonly),.img_size(image_size),
  .drive_present(hdd_present),.busy()
 );
endmodule
