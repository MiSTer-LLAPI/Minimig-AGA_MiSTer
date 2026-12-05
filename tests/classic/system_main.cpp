// SPDX-License-Identifier: GPL-3.0-or-later
// Full emu integration with real hps_io file download and a synthetic ROM.
// Memory is never preloaded and the CPU is never forced to a completion state.
#include "Vclassic_system_tb.h"
#include "Vclassic_system_tb___024root.h"
#include "verilated.h"
#include <cstdio>
#include <cstdlib>
#include <cstdint>
#include <vector>
#include <fstream>
#include <iterator>
#include <stdexcept>
#include <string>

static Vclassic_system_tb *top;
static uint64_t halfstep=0;
static uint16_t result_hi=0;
static int result=-1;
static bool color_seen=false;
static int trace_reads=0;
static bool trace_enabled=false;
static std::string profile="a500";
static uint32_t fast_reads_before=0,fast_writes_before=0;
static bool fast_stage_seen=false;
static double milliseconds() { return halfstep/(2.0*113.5e6)*1000.0; }
static void monitor() {
    if(top->mon_rd && trace_reads>0) {
        --trace_reads;
        printf("R %06x %04x\n",unsigned(top->mon_addr)<<1,unsigned(top->mon_rdata));
    }
    if(!top->mon_wr) return;
    uint32_t address=uint32_t(top->mon_addr)<<1;
    if(address==0xf00004) {
        printf("CPU test stage %u at %.3f ms\n",unsigned(top->mon_data),milliseconds());
        if(trace_enabled)trace_reads=250;
        if(top->mon_data==3)printf("Applied status=%04x IDE config=%02x\n",unsigned(top->applied_status_low),unsigned(top->configured_ide));
        if(top->mon_data==2) {
            fast_stage_seen=true;
            fast_reads_before=top->ddr_read_commands;
            fast_writes_before=top->ddr_write_beats;
        }
    }
    if(address==0xdff180 && top->mon_data==0x0f00) color_seen=true;
    if(address==0xf00000) result_hi=top->mon_data;
    if(address==0xf00002) {
        uint32_t signature=(uint32_t(result_hi)<<16)|top->mon_data;
        printf("CPU mailbox at %.3f ms: %08x\n",milliseconds(),signature);
        result=(signature==0x600d0001 && color_seen)?0:1;
    }
}
static void half() {
    auto *r=top->rootp;
    unsigned phase=halfstep%8;
    r->classic_system_tb__DOT__emu__DOT__pll__DOT__c114=!(phase&1);
    r->classic_system_tb__DOT__emu__DOT__pll__DOT__csys=phase<4;
    top->clk_50=(halfstep/2)&1;
    top->eval();
    ++halfstep;
    if(phase==0) monitor();
}
static void cycles(unsigned n) { for(uint64_t i=0;i<uint64_t(n)*8;++i) half(); }
static void hps_word(uint16_t value,bool backpressure=false) {
    unsigned waited=0;
    while(backpressure && top->hps_wait) {
        cycles(1);
        if(++waited>200000) throw std::runtime_error("IOCTL_WAIT did not clear");
    }
    top->hps_din=value;top->hps_strobe=1;cycles(1);
    top->hps_strobe=0;cycles(3); // includes hps_io's two-stage write pipeline
}
static void file_command(std::initializer_list<uint16_t> words) {
    top->hps_fpga=1;cycles(2);
    for(auto word:words)hps_word(word);
    top->hps_fpga=0;cycles(4);
}
static void ui_command(std::initializer_list<uint16_t> words) {
    top->hps_uio=1;cycles(2);
    for(auto word:words)hps_word(word);
    top->hps_uio=0;cycles(4);
}
static bool run_guest(uint16_t expected_status) {
    result=-1;result_hi=0;color_seen=false;fast_stage_seen=false;
    fast_reads_before=top->ddr_read_commands;fast_writes_before=top->ddr_write_beats;
    trace_reads=trace_enabled?250:0;
    const uint64_t end=halfstep+uint64_t(2.0*113.5e6*0.1);
    while(halfstep<end && result<0 && !top->rom_error)half();
    printf("Final: loaded=%d ROM-error=%d CPU-reset-n=%d halt=%d AS=%d address=%06x\n",top->rom_loaded,top->rom_error,top->dbg_cpu_rst,top->dbg_cpuhlt,top->dbg_chip_as,unsigned(top->dbg_chip_addr)<<1);
    bool passed=result==0 && top->rom_loaded && !top->rom_error && top->applied_status_low==expected_status;
    if(profile!="a500") {
        uint32_t reads=top->ddr_read_commands-fast_reads_before;
        uint32_t writes=top->ddr_write_beats-fast_writes_before;
        bool ide_visible=top->ide_selected_cycles && top->gayle_selected_cycles;
        passed=passed && fast_stage_seen && reads && writes && top->configured_ide==(profile=="a600"?3:0) &&
               (profile=="a600"?ide_visible:(!top->ide_selected_cycles && !top->gayle_selected_cycles));
        printf("Profile %s: DDR reads=%u writes=%u; IDE selected cycles=%u Gayle=%u\n",
               profile.c_str(),reads,writes,unsigned(top->ide_selected_cycles),unsigned(top->gayle_selected_cycles));
    }
    return passed;
}
int main(int argc,char **argv) {
    if(argc<2){fprintf(stderr,"usage: %s ROM [--trace] [--reset-after-pass] [--profile=a500|a500plus|a600]\n",argv[0]);return 2;}
    bool reset_after_pass=false;
    for(int i=2;i<argc;++i) {
        std::string arg=argv[i];
        if(arg=="--trace")trace_enabled=true;
        else if(arg=="--reset-after-pass")reset_after_pass=true;
        else if(arg.rfind("--profile=",0)==0)profile=arg.substr(10);
        else {fprintf(stderr,"Unknown argument: %s\n",argv[i]);return 2;}
    }
    if(profile!="a500" && profile!="a500plus" && profile!="a600") {
        fprintf(stderr,"Unknown profile: %s\n",profile.c_str());return 2;
    }
    Verilated::commandArgs(argc,argv);Verilated::assertOn(false);
    std::ifstream f(argv[1],std::ios::binary);
    std::vector<uint8_t> rom((std::istreambuf_iterator<char>(f)),{});
    if(rom.size()!=0x40000){fprintf(stderr,"Expected synthetic 256 KiB ROM\n");return 2;}
    top=new Vclassic_system_tb;
    top->reset=1;top->hps_fpga=0;top->hps_uio=0;top->hps_strobe=0;top->hps_din=0;
    // Execute the PLL model's initial assignments with its clocks still low.
    // Otherwise the first half() drives a rising edge before the first eval(),
    // which overwrites c114/csys back to zero and starts csys alone at phase 1.
    // Settling first preserves the intended coincident phase-0 clock edges.
    top->clk_50=0;top->eval();
    cycles(64);top->reset=0;cycles(1000);
    // Generic Main status protocol. Extended profiles deliberately request
    // 2 MiB Chip and 8 MiB Fast RAM; no internal configuration is forced.
    uint16_t status=profile=="a500"?0:uint16_t(0x360|(profile=="a500plus"?2:4));
    ui_command({0x1e,status,0,0,0,0,0,0,0});
    ui_command({0x01,0});
    if(profile!="a500") {
        // Mount metadata for a synthetic 1 MiB raw master image in slot 4.
        // IDENTIFY uses metadata only; this bench does not service disk blocks.
        // The Plus profile must keep native IDE disabled even with media mounted.
        ui_command({0x1d,0,0x10,0,0});
        ui_command({0x1c,0x10});
    }
    cycles(1000);
    if(top->rom_loaded)throw std::runtime_error("CPU released before a ROM download");
    try {
        file_command({0x55,0});
        file_command({0x53,1});
        top->hps_fpga=1;cycles(2);hps_word(0x54);
        for(size_t i=0;i<rom.size();++i) {
            hps_word(rom[i],true);
            if((i&0xffff)==0xffff){printf("ROM bytes sent: %zu / %zu (%.3f ms simulated)\n",i+1,rom.size(),milliseconds());fflush(stdout);}
        }
        while(top->hps_wait)cycles(1);
        top->hps_fpga=0;cycles(4);
        file_command({0x53,0});
    } catch(const std::exception &e) {
        fprintf(stderr,"Download failed: %s; loaded=%d error=%d reset=%d halt=%d AS=%d addr=%06x\n",e.what(),top->rom_loaded,top->rom_error,top->dbg_reset_d,top->dbg_cpuhlt,top->dbg_chip_as,unsigned(top->dbg_chip_addr)<<1);
        return 2;
    }
    bool passed=run_guest(status);
    if(passed && reset_after_pass) {
        printf("Applying external RESET; rebooting without another HPS upload or mount\n");
        // Drive only the public board input. The SDRAM model retains its
        // cells through controller initialisation; nothing is reloaded here.
        top->reset=1;cycles(64);top->reset=0;cycles(1000);
        passed=top->rom_loaded && !top->rom_error && !top->dbg_cpu_rst;
        if(!passed)fprintf(stderr,"Reset did not retain a valid ROM and hold the guest: loaded=%d error=%d reset-n=%d\n",
                          top->rom_loaded,top->rom_error,top->dbg_cpu_rst);
        else passed=run_guest(status);
    }
    if(passed)printf("PASS Classic full system (%s): generic HPS ROM upload, CPU reset vectors, CIA, ChipRAM, custom registers%s%s\n",
                     profile.c_str(),profile=="a500"?"":", 2 MiB Chip non-aliasing, 8 MiB Fast Autoconfig/DDR and model-specific IDE",
                     reset_after_pass?", external-reset reboot without reupload":"");
    else fprintf(stderr,"FAIL Classic full system (mailbox result %d)\n",result);
    top->final();delete top;return passed?0:1;
}
