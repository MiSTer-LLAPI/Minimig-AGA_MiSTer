#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
set -euo pipefail
cd "$(dirname "$0")/../.."
out=${JOTEGO_PHASE_BUILD:-$(mktemp -d "${TMPDIR:-/tmp}/amiga-classic-jtphase.XXXXXX")}
mkdir -p "$out"
out=$(cd "$out" && pwd)
verilator --binary --timing -j 2 -Wno-fatal -Wno-MULTIDRIVEN -Wno-UNOPTFLAT -Wno-BLKANDNBLK \
 -DSIMULATION -DJTFRAME_MCLK=28375160 --top-module jotego_phase_tb -Mdir "$out/obj" \
 -Irtl/fx68k tests/classic/jotego_phase_tb.sv \
 rtl/amiga_clk.v rtl/minimig_m68k_bridge.v rtl/fx68k/fx68k.sv \
 rtl/fx68k/uaddrPla.sv rtl/fx68k/fx68kAlu.sv \
 rtl/classic/jotego/jtframe_m68k.v rtl/classic/jotego/jtframe_68kdtack_cen.v \
 rtl/classic/jotego/jtframe_freqinfo.v rtl/classic/jotego/jtframe_bcd_cnt.v \
 rtl/classic/jotego/experimental/classic_jtframe_phase_fence.sv \
 > "$out/build.log" 2>&1 || { tail -60 "$out/build.log"; exit 1; }
cp rtl/fx68k/microrom.mem rtl/fx68k/nanorom.mem "$out/"
run_case() {
 local log=$1
 shift
 (cd "$out" && ./obj/Vjotego_phase_tb "$@" | tee "$log")
 # The pinned vendor's overflow guard uses $finish. Require the fixture's
 # explicit post-check success line as well as a zero process exit status.
 awk '/^PASS JTFRAME phase fence: / { ok=1 } END { exit !ok }' "$out/$log"
}
if [[ $# -gt 0 ]];then
 run_case simulation.log "$@"
else
 # Fetch code on the chip bus and in FastRAM. Offset the backend latencies
 # through all four chipset slots; every scenario must see odd phase debt.
 for mode in 0 1;do
  for offset in 0 1 2 3;do
   run_case "simulation-code$mode-delay$offset.log" "+FAST_CODE=$mode" "+DELAY=$offset"
  done
 done
 for mode in 0 1;do
  run_case "simulation-long-code$mode.log" "+FAST_CODE=$mode" +DELAY=3 +LONG=1
 done
fi
printf 'JTFRAME phase experiment logs: %s\n' "$out"
