#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
set -euo pipefail
cd "$(dirname "$0")/../.."
testdir=$(mktemp -d)
trap 'rm -rf "$testdir"' EXIT
iverilog -g2012 -DJTFRAME_MCLK=28375160 \
  -s jotego_characterization_tb -o "$testdir/jotego.vvp" \
  tests/classic/jotego_characterization_tb.sv \
  rtl/classic/jotego/jtframe_68kdtack_cen.v \
  rtl/classic/jotego/jtframe_freqinfo.v \
  rtl/classic/jotego/jtframe_bcd_cnt.v
vvp "$testdir/jotego.vvp"
