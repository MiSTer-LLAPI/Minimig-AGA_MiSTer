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

static Vclassic_system_tb *top;
static uint64_t halfstep=0;
static uint16_t result_hi=0;
static int result=-1;
static bool color_seen=false;
static int trace_reads=0;
static double milliseconds() { return halfstep/(2.0*113.5e6)*1000.0; }
static void monitor() {
    if(top->mon_rd && trace_reads>0) {
        --trace_reads;
        printf("R %06x %04x\n",unsigned(top->mon_addr)<<1,unsigned(top->mon_rdata));
    }
    if(!top->mon_wr) return;
    uint32_t address=uint32_t(top->mon_addr)<<1;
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
int main(int argc,char **argv) {
    if(argc<2){fprintf(stderr,"usage: %s ROM [--trace]\n",argv[0]);return 2;}
    Verilated::commandArgs(argc,argv);Verilated::assertOn(false);
    std::ifstream f(argv[1],std::ios::binary);
    std::vector<uint8_t> rom((std::istreambuf_iterator<char>(f)),{});
    if(rom.size()!=0x40000){fprintf(stderr,"Expected synthetic 256 KiB ROM\n");return 2;}
    top=new Vclassic_system_tb;
    top->reset=1;top->hps_fpga=0;top->hps_uio=0;top->hps_strobe=0;top->hps_din=0;
    cycles(64);top->reset=0;cycles(1000);
    // Generic Main protocol: status=0 selects the default A500/OCS profile.
    ui_command({0x1e,0,0,0,0,0,0,0,0});
    ui_command({0x01,0});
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
    trace_reads=argc>2?100:0;
    const uint64_t end=halfstep+uint64_t(2.0*113.5e6*0.1);
    while(halfstep<end && result<0 && !top->rom_error)half();
    printf("Final: loaded=%d ROM-error=%d CPU-reset-n=%d halt=%d AS=%d address=%06x\n",top->rom_loaded,top->rom_error,top->dbg_cpu_rst,top->dbg_cpuhlt,top->dbg_chip_as,unsigned(top->dbg_chip_addr)<<1);
    bool passed=result==0 && top->rom_loaded && !top->rom_error;
    if(passed)printf("PASS Classic full system: generic HPS ROM upload, CPU reset vectors, CIA, ChipRAM, custom registers\n");
    else fprintf(stderr,"FAIL Classic full system (mailbox result %d)\n",result);
    top->final();delete top;return passed?0:1;
}
