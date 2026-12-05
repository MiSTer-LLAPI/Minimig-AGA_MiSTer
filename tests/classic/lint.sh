#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
cpu=${1:-fx68k}
case "$cpu" in fx68k|nuked|jtframe) ;; *) echo 'CPU must be fx68k, nuked or jtframe' >&2; exit 2;; esac
out=${CLASSIC_LINT_DIR:-$(mktemp -d)}
mkdir -p "$out"
python3 tests/classic/prepare_sim.py "$out"
python3 tests/classic/sources.py "$cpu" "$out" > "$out/$cpu.sources.list"
mapfile -t sources < "$out/$cpu.sources.list"
defines=(-DAMIGA_CLASSIC)
[[ "$cpu" != nuked ]] || defines+=(-DAMIGA_CLASSIC_NUKED)
[[ "$cpu" != jtframe ]] || defines+=(-DAMIGA_CLASSIC_JTFRAME -DJTFRAME_MCLK=28375160)
# The shared upstream RTL uses Quartus constructs requiring these same
# compatibility waivers in its existing full-system simulation. Warnings are
# retained in the log; this is elaboration, not FPGA synthesis/timing closure.
verilator --lint-only --timing -Wno-fatal -Wno-PROCASSWIRE -Wno-BLKANDNBLK \
 --top-module emu "${defines[@]}" -I"$out" -I. -Irtl -Irtl/fx68k -Isys \
 "${sources[@]}" > "$out/$cpu.log" 2>&1 || { tail -60 "$out/$cpu.log"; exit 1; }
echo "PASS full-core Verilator elaboration: $cpu (warnings: $out/$cpu.log)"
