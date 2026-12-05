#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
root=$PWD
cpu=${1:-fx68k}
case "$cpu" in fx68k|nuked|jtframe) ;; *) echo "CPU must be fx68k, nuked or experimental jtframe" >&2; exit 2;; esac
builddir=${2:-/tmp/amiga-classic-system-$cpu}
profile=${3:-a500}
case "$profile" in a500|a500plus|a600) ;; *) echo "Profile must be a500, a500plus or a600" >&2; exit 2;; esac
mkdir -p "$builddir"
builddir=$(cd "$builddir" && pwd)
python3 tests/classic/prepare_sim.py "$builddir/gen"
python3 tests/classic/system_rom.py "$builddir/synthetic.rom" "$profile"
python3 tests/classic/sources.py "$cpu" "$builddir/gen" > "$builddir/sources.list"
mapfile -t sources < "$builddir/sources.list"
sha256sum "${sources[@]}" tests/classic/system_top.sv tests/classic/system_main.cpp \
 tests/classic/system_rom.py tests/classic/prepare_sim.py rtl/sdram_ctrl.v \
 rtl/sim/system/sdram_model.sv rtl/sim/system/ddr3_model.sv \
 rtl/controllers/mode.vh sys/emu_ports.vh rtl/classic/menu.vh "$builddir/gen/build_id.v" \
 rtl/fx68k/microrom.mem rtl/fx68k/nanorom.mem \
 rtl/classic/nuked/68k_ncode.txt rtl/classic/nuked/68k_ucode.txt > "$builddir/source.sha256"
macros=(-DAMIGA_CLASSIC=1)
extra_sources=(tests/classic/sdram_phase_monitor.sv)
extra_params=(-GDDR_LAT="${CLASSIC_DDR_LAT:-16}" -GDDR_WRITE_GAP="${CLASSIC_DDR_WRITE_GAP:-0}")
if [[ "$cpu" == nuked ]];then macros+=(-DAMIGA_CLASSIC_NUKED=1);fi
if [[ "$cpu" == jtframe ]];then
 macros+=(-DAMIGA_CLASSIC_JTFRAME=1 -DJTFRAME_MCLK=28375160)
 extra_sources+=(tests/classic/jotego_phase_system_monitor.sv)
fi
if [[ "${CLASSIC_DDR_LAT:-16}" -gt 4096 && "${CLASSIC_DDR_WRITE_GAP:-0}" -gt 4096 ]];then macros+=(-DJTFRAME_EXPECT_FALLBACK=1);fi
if [[ ${#extra_sources[@]} -gt 0 ]];then sha256sum "${extra_sources[@]}" >> "$builddir/source.sha256";fi
printf 'cpu=%s\nprofile=%s\nddr_lat=%s\nddr_write_gap=%s\nreboot=%s\n' "$cpu" "$profile" "${CLASSIC_DDR_LAT:-16}" "${CLASSIC_DDR_WRITE_GAP:-0}" "${SYSTEM_REBOOT:-0}" > "$builddir/build.config"
verilator --cc --exe --build --no-timing -j "${JOBS:-4}" -O3 --x-assign fast --x-initial fast \
 -Wno-fatal -Wno-WIDTH -Wno-CASEINCOMPLETE -Wno-PINMISSING -Wno-TIMESCALEMOD -Wno-MULTIDRIVEN \
 -Wno-UNOPTFLAT -Wno-BLKANDNBLK -Wno-LATCH -Wno-COMBDLY -Wno-IMPLICIT -Wno-PINCONNECTEMPTY -Wno-PROCASSWIRE \
 "${macros[@]}" "${extra_params[@]}" --top-module classic_system_tb -Mdir "$builddir/obj" \
 -CFLAGS '-O2' -I"$builddir/gen" -I"$root" -I"$root/rtl" -I"$root/rtl/fx68k" -I"$root/sys" \
 "${sources[@]}" rtl/sim/system/sdram_model.sv rtl/sim/system/ddr3_model.sv \
 tests/classic/system_top.sv "${extra_sources[@]}" "$root/tests/classic/system_main.cpp" > "$builddir/build.log" 2>&1 || { tail -50 "$builddir/build.log"; exit 1; }
# Both CPU implementations read their unmodified microcode through readmemh.
cp rtl/fx68k/microrom.mem rtl/fx68k/nanorom.mem "$builddir/"
if [[ "$cpu" == nuked ]];then cp rtl/classic/nuked/68k_ncode.txt rtl/classic/nuked/68k_ucode.txt "$builddir/";fi
args=(synthetic.rom "--profile=$profile")
if [[ -n "${SYSTEM_TRACE:-}" ]];then args+=(--trace);fi
if [[ -n "${SYSTEM_REBOOT:-}" ]];then args+=(--reset-after-pass);fi
(cd "$builddir" && ./obj/Vclassic_system_tb "${args[@]}" | tee simulation.log)
