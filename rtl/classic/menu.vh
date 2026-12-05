// Core-owned menu, consumed by the ordinary Main MiSTer CONF_STR parser.
// This identifier deliberately does not enable Main's Minimig frontend.
localparam CONF_STR = {
 "AmigaClassic;UART115200:230400,MIDI;",
 "F1,ROM,Load Kickstart;",
 "S0,ADF,DF0;S1,ADF,DF1;S2,ADF,DF2;S3,ADF,DF3;",
 "H1S4,HDF,IDE master;H1S5,HDF,IDE slave;",
 "-;",
 "P1,Machine;",
 "P1O[2:1],Model,A500,A500 Plus,A600;",
`ifdef AMIGA_CLASSIC_NUKED
 "P1-,CPU: Nuked 68000 (experimental);",
`elsif AMIGA_CLASSIC_JTFRAME
 "P1-,CPU: JTFRAME / FX68K (experimental);",
`else
 "P1-,CPU: FX68K 68000;",
`endif
 "P1O3,Video standard,PAL,NTSC;",
 "H0P1O4,A500 chipset,OCS,ECS;",
 "P1O[6:5],Chip RAM,Model default,512K,1M,2M;",
 "H0P1O7,Slow RAM,None,512K;",
 "P1O[9:8],Fast RAM,None,2M,4M,8M;",
 "H2P1OA,RTC expansion,Off,On;",
 "H1P1OB,Native IDE,On,Off;",
 "P1O[17:16],Floppy drives,1,2,3,4;",
 "P1-;",
 "P1-,Hardware changes apply on reset;",
 "P2,Controllers;",
 "P2O[13:12],USER port,USB only,LLAPI 2P,SNAC joystick,SNAC mouse;",
 "P2OE,Swap joystick ports,Off,On;",
 "P2OF,Extra pad buttons,Off,CD32-compatible;",
 "P2-,Controller changes apply on reset;",
 "P3,Audio and video;",
 "P3O[19:18],Stereo separation,100%,75%,50%,Mono;",
 "P3O[22:20],Scandoubler effect,None,HQ2x,CRT 25%,CRT 50%,CRT 75%;",
 "P3O[24:23],Aspect ratio,4:3,Full screen,ARC1,ARC2;",
 "P3O[26:25],Blending,Off,Vertical,Horizontal,Both;",
 "P3O[45:43],Scale,Normal,V-Integer,Narrower HV-Integer,Wider HV-Integer;",
 "P3O[50],Paula volume,Digital,PWM;",
 "-;",
 "R0,Reset and apply settings;",
 "J,Fire,Button 2,Yellow,Green,RT,LT,Pause;",
 "jn,A,B,X,Y,R,L,Start;",
 "I,Use a 256K or 512K raw ROM;",
 "V,v",`BUILD_DATE
};
