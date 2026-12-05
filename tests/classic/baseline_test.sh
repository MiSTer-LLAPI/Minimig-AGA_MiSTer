#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
set -euo pipefail
cd "$(dirname "$0")/../.."
build=$(mktemp -d "${TMPDIR:-/tmp}/amiga-classic-baseline.XXXXXX")
trap 'rm -rf "$build"' EXIT
iverilog -g2012 -DAMIGA_CLASSIC -s config_tb -o "$build/config.vvp" \
 tests/classic/config_tb.sv rtl/userio.v
vvp "$build/config.vvp"
iverilog -g2012 -DAMIGA_CLASSIC -s cpu_wrapper_tb -o "$build/cpu.vvp" \
 tests/classic/cpu_wrapper_tb.sv rtl/classic/cpu_wrapper_classic.v
vvp "$build/cpu.vvp"
iverilog -g2012 -DAMIGA_CLASSIC -s gayle_tb -o "$build/gayle.vvp" \
 tests/classic/gayle_tb.sv rtl/gayle.v rtl/ide.v rtl/sim/system/sim_lib/dpram.sv
vvp "$build/gayle.vvp"
