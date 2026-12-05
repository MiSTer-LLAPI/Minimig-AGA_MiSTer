`timescale 1ns/1ps
module profile_tb;
 reg [127:0] status=0;
 reg [1:0] hdd_present=3;
 wire [5:0] chipset,ide;
 wire [7:0] memory;
 wire [4:0] floppy;
 wire [3:0] joystick;
 wire [11:0] video;
 wire [1:0] audio_mix;
 wire rtc_enable;
 wire [15:0] menu_mask;
 wire [127:0] normalized_status;
 classic_profile dut(.*);
 integer m,e,c,s,f,actual_model,tests=0;
 reg [1:0] expected_chip;
 initial begin
  for(m=0;m<4;m=m+1)for(e=0;e<2;e=e+1)for(c=0;c<4;c=c+1)
  for(s=0;s<2;s=s+1)for(f=0;f<4;f=f+1)begin
   status=0;status[2:1]=m;status[4]=e;status[6:5]=c;
   status[7]=s;status[9:8]=f;#1;
   actual_model=m==3?0:m;
   if(normalized_status[2:1]!==actual_model[1:0])$fatal(1,"reserved model normalization");
   if((chipset & ~6'b001010)!=0)$fatal(1,"unsupported chipset bits");
   if(chipset[3] !== ((actual_model!=0)||e!=0))$fatal(1,"OCS/ECS model mismatch");
   if(memory[7:6]!=0 || memory[3])$fatal(1,"unsupported expansion or slow memory");
   if(memory[5:4]!==f[1:0])$fatal(1,"2/4/8M Fast RAM encoding");
   if(memory[2]!==((actual_model==0)&&s!=0))$fatal(1,"Slow RAM only belongs to A500");
   case(c)
    0:expected_chip=actual_model==0?0:1;
    1:expected_chip=actual_model==0?0:1;
    2:expected_chip=1;
    3:expected_chip=3;
   endcase
   if(actual_model==0 && !e)expected_chip=0;
   if(memory[1:0]!==expected_chip)$fatal(1,"chip size model=%0d ECS=%0d option=%0d got=%0d",m,e,c,memory[1:0]);
   if(ide!==(actual_model==2?6'd7:6'd0))$fatal(1,"native IDE on wrong model");
   if(rtc_enable!==(actual_model==1))$fatal(1,"stock RTC belongs to Plus");
   if(menu_mask!=={13'd0,actual_model==1,actual_model!=2,actual_model!=0})$fatal(1,"model menu masks");
   status[10]=1;status[11]=1;#1;
   if(!rtc_enable || ide!=0)$fatal(1,"RTC expansion or IDE disable");
   tests=tests+1;
  end
  for(c=0;c<8;c=c+1)begin
   status=0;status[22:20]=c;status[45:43]=c;#1;
   if(video[2:0] !== (c>4?3'd0:c[2:0]))$fatal(1,"reserved video effect");
   if(normalized_status[45:43] !== (c>3?3'd0:c[2:0]))$fatal(1,"reserved scaling mode");
  end
  for(c=0;c<4;c=c+1)begin
   status=0;status[17:16]=c;status[19:18]=c;status[14]=c[0];status[15]=c[1];#1;
   if(floppy!=={1'b0,c[1:0],2'b00})$fatal(1,"normal speed floppy count");
   if(audio_mix!==c[1:0] || joystick!=={c[0],c[1],2'b00})$fatal(1,"audio/controller mapping");
  end
  status=0;status[2:1]=2;
  for(c=0;c<4;c=c+1)begin hdd_present=c;#1;if(ide!=={3'd0,c[1:0],1'b1})$fatal(1,"master/slave mapping");end
  $display("PASS profile: %0d model/RAM combinations, OCS/ECS bounds, A600 IDE, RTC, reserved menu values and controller/video encoding",tests);
  $finish;
 end
endmodule
