// SPDX-License-Identifier: GPL-3.0-or-later
// Amiga Classic settings. No Main/Minimig configuration layout is consumed.
module classic_profile(
 input [127:0] status,
 input [1:0] hdd_present,
 output [5:0] chipset,
 output [7:0] memory,
 output [5:0] ide,
 output [4:0] floppy,
 output [3:0] joystick,
 output [11:0] video,
 output [1:0] audio_mix,
 output rtc_enable,
 output [15:0] menu_mask,
 output [127:0] normalized_status
);
 function automatic [127:0] normalize(input [127:0] value);
 begin
  normalize = value;
  if(value[2:1] == 3) normalize[2:1] = 0;
  if(value[22:20] > 4) normalize[22:20] = 0;
  if(value[45:43] > 3) normalize[45:43] = 0;
  // Model default is the safe replacement for a physically invalid size.
  if(normalize[2:1] != 0 && value[6:5] == 1)
   normalize[6:5] = 0;
  if(normalize[2:1] == 0 && !value[4] && value[6:5] > 1)
   normalize[6:5] = 0;
 end
 endfunction
 assign normalized_status = normalize(status);
 wire [1:0] model = normalized_status[2:1];
 wire ecs = (model != 0) || normalized_status[4];
 reg [1:0] chip;
 always @* begin
  case(normalized_status[6:5])
   0: chip = model == 0 ? 0 : 1; // 512K A500, 1M Plus/A600
   1: chip = 0;
   2: chip = 1;
   3: chip = 3;                 // Minimig encoding: 3 = 2M
  endcase
  if(!ecs) chip=0;             // OCS Agnus address limit
  if(model!=0 && chip==0) chip=1;
 end
 assign chipset = {2'b00,ecs,1'b0,status[3],1'b0};
 assign memory = {2'b00,status[9:8],1'b0,(model==0 && status[7]),chip};
 assign ide = (model==2 && !status[11]) ? {3'b000,hdd_present,1'b1} : 6'd0;
 assign floppy = {1'b0,status[17:16],2'b00}; // normal-speed 1..4 drives
 assign joystick = {status[14],status[15],2'b00};
 assign video = {status[26:25],status[24:23],5'd0,normalized_status[22:20]};
 assign audio_mix = status[19:18];
 assign rtc_enable = (model==1) || status[10];
 // H0 A500-only options, H1 native A600 IDE, H2 expansion RTC.
 assign menu_mask = {13'd0,model==1,model!=2,model!=0};
endmodule
