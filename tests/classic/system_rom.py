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

profile=sys.argv[2] if len(sys.argv)>2 else 'a500'
if profile not in ('a500','a500plus','a600'):
    raise SystemExit('Profile must be a500, a500plus or a600')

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
def read_b(address): w(0x1039);absolute(address) # move.b (abs).l,d0
def read_w(address): w(0x3039);absolute(address) # move.w (abs).l,d0
def check_b(address,expected,mask=0xff):
    read_b(address);w(0x0200,mask,0x0c00,expected);fail_if_ne()
def check_w(address,expected,mask=0xffff):
    read_w(address);w(0x0240,mask,0x0c40,expected);fail_if_ne()
def check_l(address,expected):
    w(0x2239);absolute(address) # move.l (abs).l,d1
    w(0x0c81);absolute(expected);fail_if_ne()
def wait_byte(address,mask,expected):
    # Bounded by the simulator timeout; no synthetic acknowledgement is used.
    loop=len(code)
    read_b(address);w(0x0200,mask,0x0c00,expected)
    offset=loop-(len(code)+2);w(0x6600,offset & 0xffff)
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
w(0x3039);absolute(0xdff07c)          # OCS default, ECS in Plus/A600 profiles
w(0x0c40,0xffff if profile=='a500' else 0xfffc)
fail_if_ne()
if profile!='a500':
    move_w(1,0xf00004)              # passive test-stage mailbox
    # Distinct contents across every 512 KiB bank detect an accidental alias
    # to the default 512 KiB/1 MiB profile. Exercise the top Chip RAM word too.
    chip_addresses=(0x010000,0x090000,0x110000,0x190000,0x1ffffc)
    chip_values=(0x10203040,0x50607080,0x91a2b3c4,0xd5e6f708,0x55aa9966)
    for address,value in zip(chip_addresses,chip_values):move_l(value,address)
    for address,value in zip(chip_addresses,chip_values):check_l(address,value)
    move_b(0x3c,0x1fffff)
    check_l(0x1ffffc,0x55aa993c)

    move_w(2,0xf00004)
    check_w(0xe80000,0xe000,0xf000)  # 24-bit Fast RAM Autoconfig board
    check_w(0xe80002,0x0000,0xf000)  # size nibble: 8 MiB
    move_b(0x20,0xe80048)           # configure board at $200000
    # Once configured, $E8 is an unmapped bus address; do not assume a read
    # value there. The guest checks RAM and the bench requires actual DDR I/O.
    # Includes the 64-bit DDR boundary at +6 and the upper end of 8 MiB.
    fast_addresses=(0x200000,0x200006,0x20000c,0x201000,0x600000,0x9ffffc)
    fast_values=(0x89abcdef,0x01234567,0x76543210,0xdeadbeef,0x13579bdf,0x2468ace0)
    for address,value in zip(fast_addresses,fast_values):move_l(value,address)
    for address,value in zip(fast_addresses,fast_values):check_l(address,value)
    move_b(0xa5,0x200000)           # UDS byte write
    move_b(0x5a,0x200001)           # LDS byte write
    check_l(0x200000,0xa55acdef)
    move_b(0x3c,0x9fffff)
    check_l(0x9ffffc,0x2468ac3c)
    # JTFRAME integration diagnostic: both TAS byte lanes, then force a
    # cache eviction and reread the physical DDR value, not just cached data.
    move_w(0x1234,0x201100)
    w(0x4af9);absolute(0x201100)    # TAS (abs).l, UDS read/modify/write
    check_w(0x201100,0x9234)
    w(0x4af9);absolute(0x201101)    # TAS (abs).l, LDS read/modify/write
    check_w(0x201100,0x92b4)
    for address,value in ((0x201900,0x5aa5),(0x202100,0x3cc3)):
        move_w(value,address);check_w(address,value)
    check_w(0x201100,0x92b4)
    # Fetch and execute a guest-written function in FastRAM, return to ROM.
    move_l(0x70074e75,0x202000)     # MOVEQ #7,D0; RTS
    w(0x4eb9);absolute(0x202000)    # JSR (abs).l
    w(0x0c40,7);fail_if_ne()
    for address,value in zip(chip_addresses[:-1],chip_values[:-1]):check_l(address,value)

    move_w(3,0xf00004)
    move_w(0,0xde1000)             # reset Gayle ID serial sequence
    if profile=='a600':
        for value in (0x80,0x80,0,0x80):check_b(0xde1000,value,0x80)
        # Native Gayle register readback verifies the $DA decode and UDS lane.
        move_b(0xa0,0xdab000)
        check_b(0xdab000,0xa0,0xf0)
        move_b(0xa0,0xda2018)      # select mounted master
        check_b(0xda201c,0x40,0xc1)
        check_b(0xda3018,0x40,0xc1)
        move_b(0x80,0xdaa000)      # enable Gayle IDE IRQ (CPU SR masks it)
        move_w(4,0xf00004)
        move_b(0xec,0xda201c)      # ATA IDENTIFY; generated from mount metadata
        wait_byte(0xda3018,0x88,0x08)
        check_b(0xda9000,0x80,0x80) # alternate status must retain IRQ
        check_b(0xda201c,0x48,0xc9) # normal status acknowledges it
        check_b(0xda9000,0x00,0x80)
        # Gayle exposes ATA words byte-swapped to the big-endian CPU.
        expected={0:0x4000,47:0x0180,49:0x0002,60:0x0008,61:0x0000}
        for index in range(256):
            read_w(0xda2000)
            if index in expected:w(0x0c40,expected[index]);fail_if_ne()
        wait_byte(0xda3018,0x88,0)
        move_w(5,0xf00004)
        move_b(6,0xda3018)         # native CS2 software reset + nIEN
        move_b(2,0xda3018)         # release SRST, leave IRQ disabled
        wait_byte(0xda3018,0x80,0)
        check_b(0xda2008,1)        # ATA reset signature
        check_b(0xda200c,1)
        check_b(0xda2010,0)
        check_b(0xda2014,0)
    else:
        # No particular unmapped read value is assumed. The passive observer
        # requires zero native IDE/Gayle selects despite these CPU accesses
        # and identical mounted-image metadata in the host frontend.
        for _ in range(4):read_b(0xde1000)
        move_b(0xa0,0xdab000)
        read_b(0xdab000)
        read_b(0xda201c)
        read_b(0xda3018)
move_l(0x600d0001,0xf00000)
w(0x60fe)                           # bra.s forever after success
fail=len(code)
move_l(0xbad00001,0xf00000)
w(0x60fe)
for branch in branches:
    struct.pack_into(">h",code,branch+2,fail-(branch+2))
rom[0x100:0x100+len(code)]=code
out=Path(sys.argv[1]);out.parent.mkdir(parents=True,exist_ok=True);out.write_bytes(rom)
print(f"Synthetic CC0 ROM ({profile}): {len(rom)} bytes, {len(code)} bytes of 68000 code")
