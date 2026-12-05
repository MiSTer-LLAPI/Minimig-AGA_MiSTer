#!/usr/bin/env python3
# SPDX-License-Identifier: CC0-1.0
"""Generate an original 256 KiB 68000 diagnostic ROM. No Kickstart is used.

The executable checks its own CIA/ChipRAM/custom-register reads, then writes
an explicit PASS/FAIL mailbox. A simulator cannot pass merely by loading it.
Instruction words are emitted directly, so no external assembler is required.
SP=0x7fffc and reset PC=0xf80100. The program and generator are CC0-1.0.
"""
from pathlib import Path
import struct
import sys

rom=bytearray(b"\xff"*0x40000)
struct.pack_into(">II",rom,0,0x0007fffc,0x00f80100)
code=bytearray()
branches=[]
def w(*values):
    for value in values: code.extend(struct.pack(">H",value))
def absolute(value): w(value >> 16,value & 0xffff)
def move_b(value,address): w(0x13fc,value);absolute(address)
def move_w(value,address): w(0x33fc,value);absolute(address)
def move_l(value,address): w(0x23fc);absolute(value);absolute(address)
def fail_if_ne():
    branches.append(len(code));w(0x6600,0)
w(0x46fc,0x2700)                     # move.w #$2700,sr
move_b(3,0xbfe201)                   # CIAA DDRA: overlay and LED outputs
move_b(2,0xbfe001)                   # CIAA PRA: remove ROM overlay
w(0x1039);absolute(0xbfe201)          # move.b CIAA_DDRA,d0
w(0x0200,0x0003,0x0c00,0x0003)      # andi.b #3,d0; cmpi.b #3,d0
fail_if_ne()
w(0x1039);absolute(0xbfe001)          # move.b CIAA_PRA,d0
w(0x0200,0x0003,0x0c00,0x0002)
fail_if_ne()
move_l(0x12345678,0x010000)
w(0x2239);absolute(0x010000)          # move.l ChipRAM,d1
w(0x0c81,0x1234,0x5678)              # cmpi.l #$12345678,d1
fail_if_ne()
move_b(0xa5,0x010001)                # exercise LDS byte mask
w(0x3239);absolute(0x010000)
w(0x0c41,0x12a5)
fail_if_ne()
move_w(0x7fff,0xdff096)              # clear DMACON
move_w(0x8200,0xdff096)              # set DMA master
w(0x3039);absolute(0xdff002)          # DMACONR
w(0x0240,0x03ff,0x0c40,0x0200)
fail_if_ne()
move_w(0x0f00,0xdff180)              # COLOR00 (also checked by bus monitor)
w(0x3039);absolute(0xdff07c)          # DENISEID must be OCS in A500 default
w(0x0c40,0xffff)
fail_if_ne()
move_l(0x600d0001,0xf00000)
w(0x60fe)                           # bra.s forever after success
fail=len(code)
move_l(0xbad00001,0xf00000)
w(0x60fe)
for branch in branches:
    struct.pack_into(">h",code,branch+2,fail-(branch+2))
rom[0x100:0x100+len(code)]=code
out=Path(sys.argv[1]);out.parent.mkdir(parents=True,exist_ok=True);out.write_bytes(rom)
print(f"Synthetic CC0 ROM: {len(rom)} bytes, {len(code)} bytes of 68000 code")
