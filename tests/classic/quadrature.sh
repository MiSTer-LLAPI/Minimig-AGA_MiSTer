#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
set -euo pipefail
cd "$(dirname "$0")/../.."
testdir=$(mktemp -d)
trap 'rm -rf "$testdir"' EXIT
iverilog -g2012 -DAMIGA_CLASSIC -s quadrature_tb -o "$testdir/quadrature.vvp" \
  tests/classic/quadrature_tb.sv rtl/userio.v \
  rtl/classic/input/classic_controllers.sv \
  rtl/controllers/amiga_serial.sv rtl/controllers/llapi.sv rtl/controllers/joydb15.v
vvp "$testdir/quadrature.vvp"
