#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
set -euo pipefail
cd "$(dirname "$0")/../.."
build=$(mktemp -d "${TMPDIR:-/tmp}/amiga-classic-floppy.XXXXXX")
trap 'rm -rf "$build"' EXIT
python3 tests/classic/floppy_vectors.py "$build"
iverilog -g2012 -s floppy_codec_tb -o "$build/codec.vvp" \
 tests/classic/floppy_codec_tb.sv rtl/classic/floppy/classic_mfm_sector.sv
vvp "$build/codec.vvp" +VECTORS="$build"
iverilog -g2012 -s floppy_adf_tb -o "$build/adf.vvp" \
 tests/classic/floppy_adf_tb.sv rtl/classic/floppy/classic_mfm_sector.sv rtl/classic/floppy/classic_adf.sv
vvp "$build/adf.vvp" +VECTORS="$build"
iverilog -g2012 -DAMIGA_CLASSIC -s floppy_paula_tb -o "$build/paula.vvp" \
 tests/classic/floppy_paula_tb.sv rtl/classic/floppy/classic_mfm_sector.sv rtl/classic/floppy/classic_adf.sv \
 rtl/paula_floppy.v rtl/paula_floppy_fifo.v \
 rtl/MiSTerFloppyi2c.v rtl/MiSTerFloppyPLL.v rtl/MiSTerFloppyRAWIO.v \
 rtl/MiSTerFloppySHUGART.v rtl/MiSTerFloppyFifo.v rtl/MiSTerFloppyVirtualFluxDrive.v
vvp "$build/paula.vvp" +VECTORS="$build"
