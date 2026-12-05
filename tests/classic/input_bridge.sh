#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
set -euo pipefail
cd "$(dirname "$0")/../.."
testdir=$(mktemp -d)
trap 'rm -rf "$testdir"' EXIT
iverilog -g2012 -s input_bridge_tb -o "$testdir/input.vvp" \
  tests/classic/input_bridge_tb.sv rtl/classic/input/classic_input_bridge.sv \
  rtl/ciaa.v rtl/cia_int.v rtl/cia_timera.v rtl/cia_timerb.v rtl/cia_timerd.v
vvp "$testdir/input.vvp"
