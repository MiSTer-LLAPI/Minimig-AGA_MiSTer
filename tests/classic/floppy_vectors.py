#!/usr/bin/env python3
"""Deterministic standard Amiga MFM fixture, independent of the RTL state machine.

Format/clock bits follow Main_MiSTer minimig_fdd.cpp, revision
6e943e565776eef92f198bf2d60fae41c66c1cf7 (GPL-3.0-or-later;
Dennis van Weeren, Jakub Bednarski and contributors).
"""
from pathlib import Path
import sys


def sector_words(data: bytes, track: int, sector: int, sync: int = 0x4489):
    previous = 0
    words = []

    def emit(value):
        nonlocal previous
        value &= 0x5555
        clocks = ~((value << 1) | (value >> 1) | (previous << 15)) & 0xAAAA
        previous = value | clocks
        words.append(previous)

    emit(0)
    emit(0)
    words.extend([sync, sync])
    previous = sync
    header = bytes([0xFF, track, sector, 11 - sector])
    for odd in (True, False):
        encoded = bytes((x >> 1) if odd else x for x in header)
        emit(int.from_bytes(encoded[:2], "big"))
        emit(int.from_bytes(encoded[2:], "big"))
    for _ in range(16):
        emit(0)
    header_checksum = bytes((x ^ (x >> 1)) & 0x55 for x in header)
    emit(0)
    emit(0)
    emit(int.from_bytes(header_checksum[:2], "big"))
    emit(int.from_bytes(header_checksum[2:], "big"))
    checksum = [0, 0, 0, 0]
    for i, value in enumerate(data):
        checksum[i % 4] ^= (value ^ (value >> 1)) & 0x55
    emit(0)
    emit(0)
    emit((checksum[0] << 8) | checksum[1])
    emit((checksum[2] << 8) | checksum[3])
    for odd in (True, False):
        for i in range(0, 512, 2):
            value = (data[i] << 8) | data[i + 1]
            emit((value >> 1) if odd else value)
    if sector == 10:
        for _ in range(350):
            emit(0)
    return words


def main():
    out = Path(sys.argv[1])
    out.mkdir(parents=True, exist_ok=True)
    data = bytes(((i*i + 17*i + (i >> 2)*7) ^ 0xA7) & 255 for i in range(512))
    (out / "floppy_data.hex").write_text("".join(f"{x:02x}\n" for x in data))
    for track, sector in [(7, 10), (6, 0), (6, 3)]:
        words = sector_words(data, track, sector)
        (out / f"floppy_mfm_{track}_{sector}.hex").write_text("".join(f"{x:04x}\n" for x in words))


if __name__ == "__main__":
    main()
