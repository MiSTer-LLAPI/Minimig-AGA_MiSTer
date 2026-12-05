`timescale 1ns/1ps
// Exercise the real userio F0 parser and 68000 bridge, not a second parser.
module host_bridge_tb;
 reg clk=0;always #5 clk=~clk;
 reg reset=1,request=0,download=0,wr=0;
 reg [127:0] status=0;
 reg [15:0] index=1;
 reg [26:0] addr=0;
 reg [7:0] data=0;
 wire wait_hps,bus_req,ena,stb,loaded,err;
 wire [15:0] din;
 wire [127:0] applied;
 wire io_wait;
 wire cpuhlt,cpurst,usrrst;
 wire [5:0] chipset,ide_cfg;
 wire [7:0] memory;
 wire [4:0] cpu_cfg,floppy;
 wire [2:0] cache_cfg;
 wire [11:0] floppy_ext;
 wire user_port;
 wire host_cs,host_we,host_ack;
 wire [23:0] host_adr;
 wire [15:0] host_wdat,host_rdat;
 wire [1:0] host_bs;
 wire c1,c3,cck,clk7,clk7n;
 wire [9:0] eclk;
 wire [23:1] mem_addr;
 wire [15:0] mem_data;
 wire mem_rd,mem_hwr,mem_lwr;
 reg mem_not_ready=0;
 reg grant_allow=0;

 classic_host dut(.clk(clk),.reset(reset),.reset_request(request),.status(status),
  .hdd_present(2'b11),.ioctl_download(download),.ioctl_wr(wr),.ioctl_index(index),
  .ioctl_addr(addr),.ioctl_dout(data),.ioctl_wait(wait_hps),.bus_req(bus_req),
  .bus_grant(bus_req&&grant_allow),.io_ena(ena),.io_strobe(stb),.io_din(din),
  .io_wait(io_wait),.rom_loaded(loaded),.rom_error(err),.applied_status(applied),
  .rtc_enable(),.menu_mask());
 amiga_clk clocks(.clk_28(clk),.reset_n(!reset),.clk7_en(clk7),.clk7n_en(clk7n),
  .c1(c1),.c3(c3),.cck(cck),.eclk(eclk));
 userio ui(.clk(clk),.reset(reset|usrrst),.clk7_en(clk7),
  .reg_address_in(8'd0),.data_in(16'd0),.data_out(),.pot_cnt_en(1'b0),
  ._fire0(),._fire1(),._fire0_dat(1'b1),._fire1_dat(1'b1),
  ._joy1(16'hffff),._joy2(16'hffff),.joy_ana1(16'd0),.joy_ana2(16'd0),
  .mouse_btn(3'd0),.kms_level(1'b0),.kbd_mouse_type(2'd0),.kbd_mouse_data(8'd0),
  .aud_mix(),.IO_ENA(ena),.IO_STROBE(stb),.IO_WAIT(io_wait),.IO_DIN(din),
  .memory_config(memory),.chipset_config(chipset),.floppy_config(floppy),
  .floppy_ext_drive(floppy_ext),.user_port_mode(user_port),.scanline(),.ar(),.blver(),
  .ide_config(ide_cfg),.cpu_config(cpu_cfg),.cache_config(cache_cfg),.bootrom(),
  .usrrst(usrrst),.cpurst(cpurst),.cpuhlt(cpuhlt),
  .host_cs(host_cs),.host_adr(host_adr),.host_we(host_we),.host_bs(host_bs),
  .host_wdat(host_wdat),.host_rdat(host_rdat),.host_ack(host_ack));
 minimig_m68k_bridge bridge(.clk(clk),.clk7_en(clk7),.clk7n_en(clk7n),
  .c1(c1),.c3(c3),.eclk(eclk),.vpa(1'b0),.dbr(1'b0),.dbs(1'b0),.xbs(1'b0),
  .nrdy(mem_not_ready),.bls(),.blit_nasty(1'b0),.cck(cck),.memory_config(memory[3:0]),
  ._as(1'b1),._lds(1'b1),._uds(1'b1),.r_w(1'b1),.cpu_long(1'b0),
  .long_en(),._dtack(),.rd(mem_rd),.hwr(mem_hwr),.lwr(mem_lwr),
  .address(23'd0),.address_out(mem_addr),.data(),.cpudatain(16'd0),
  .data_out(mem_data),.data_in(16'd0),.rd_cyc(),._cpu_reset(!cpurst),
  .cpu_halt(cpuhlt),.host_cs(host_cs),.host_adr(host_adr[23:1]),.host_we(host_we),
  .host_bs(host_bs),.host_wdat(host_wdat),.host_rdat(host_rdat),.host_ack(host_ack));

 reg old_mem_write=0;
 integer writes=0;
 reg [8:0] seen=0;
 reg [23:0] a;
 integer slot;
 always @(posedge clk)begin
  old_mem_write<=mem_hwr||mem_lwr;
  if((mem_hwr||mem_lwr)&&!old_mem_write)begin
   if(!cpuhlt||!cpurst||mem_hwr!=1||mem_lwr!=1)$fatal(1,"unheld/partial ROM write through actual bridge");
   a={mem_addr,1'b0};
   if(a>=24'hf80000&&a<24'hf80006)slot=(a-24'hf80000)/2;
   else if(a>=24'hfc0000&&a<24'hfc0006)slot=3+(a-24'hfc0000)/2;
   else if(a>=24'he00000&&a<24'he00006)slot=6+(a-24'he00000)/2;
   else $fatal(1,"unexpected F0 destination %h",a);
   if(seen[slot])$fatal(1,"duplicate physical write %h",a);
   seen[slot]<=1;
   if(mem_data!=={a[7:0],a[7:0]+8'd1})$fatal(1,"F0 byte order %h %h",a,mem_data);
   writes<=writes+1;
  end
  if(!ena && io_wait)$fatal(1,"host closed packet before real userio IO_WAIT completed");
 end
 task tick(input integer n);repeat(n)@(negedge clk);endtask
 task raw_byte(input integer n);
  begin addr=n;data=n;wr=1;tick(1);wr=0;tick(1);end
 endtask
 integer i;
 initial begin
  status[2:1]=2;status[6:5]=3;status[9:8]=3;status[17:16]=3;
  tick(8);reset=0;tick(32);
  if(ena||stb)$fatal(1,"configuration without bus grant");
  grant_allow=1;tick(1000);
  if({cpuhlt,cpurst,usrrst}!==3'b110)$fatal(1,"initial guest hold/reset packet");
  if(chipset!==6'b001000 || memory!==8'h33 || ide_cfg!==6'd7 || floppy!==5'd12)
   $fatal(1,"actual userio config mismatch chipset=%h memory=%h ide=%h floppy=%h",chipset,memory,ide_cfg,floppy);
  if(cpu_cfg||cache_cfg||floppy_ext||user_port)$fatal(1,"unsupported configuration leaked");
  mem_not_ready=1;download=1;tick(2);while(wait_hps)tick(1);
  raw_byte(0);raw_byte(1);
  // Four further bytes arrive while the first word is waiting for memory.
  for(i=2;i<6;i=i+1)raw_byte(i);
  wait(host_cs);tick(64);
  if(!io_wait||writes||!wait_hps)$fatal(1,"real memory wait not honored");
  download=0;tick(64);
  if(!dut.downloading||loaded||err)$fatal(1,"download finished before outstanding memory ack");
  mem_not_ready=0;
  while(dut.downloading)tick(1);tick(100);
  if(writes!=9||seen!==9'h1ff||!err||loaded||!cpuhlt||!cpurst)
   $fatal(1,"actual parser/bridge drain failed writes=%0d seen=%h",writes,seen);
  $display("PASS real host bridge: F0 framing/byte order, 9 physical mirrored writes, ownership, config, in-flight bytes and delayed acknowledgement");
  $finish;
 end
 initial begin #20000000;$fatal(1,"real bridge test timeout host=%d parserwait=%b cs=%b ack=%b",dut.state,io_wait,host_cs,host_ack);end
endmodule
