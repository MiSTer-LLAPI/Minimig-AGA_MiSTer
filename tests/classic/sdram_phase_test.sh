#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
out=${SDRAM_PHASE_BUILD:-$(mktemp -d "${TMPDIR:-/tmp}/amiga-classic-sdram-phase.XXXXXX")}
mkdir -p "$out"
python3 tests/classic/prepare_sim.py "$out/gen"
iverilog -g2012 -s sdram_phase_tb -o "$out/test.vvp" \
 tests/classic/sdram_phase_tb.sv tests/classic/sdram_phase_monitor.sv \
 rtl/amiga_clk.v "$out/gen/sdram_ctrl_sim.v" rtl/cpu_cache_new.v tests/classic/sim_lib/dpram.sv
for start in 0 2 4 6;do
 vvp "$out/test.vvp" "+phase_offset=$start" | tee "$out/start-$start.log"
done
# Three deliberate faults in disposable simulation copies demonstrate that
# the monitor rejects an earlier capture, a live-address bypass of the phase
# gate, and an incorrect registered address. Production RTL is never edited.
python3 - "$out" <<'PY'
from pathlib import Path
import sys
out=Path(sys.argv[1]);original=(out/'gen/sdram_ctrl_sim.v').read_text()
faults={
 'early': [('sdram_state <= 0;', 'sdram_state <= 1;'),
           ("? 4'd0 : sdram_state + 1'd1;", "? 4'd1 : sdram_state + 1'd1;")],
 'bypass': [('act_chip = p_act & chip_req;', 'act_chip = chip_req;')],
 'data': [('{sd_ba, sd_addr} <= row;', "{sd_ba, sd_addr} <= row ^ 15'd1;")],
}
for name,replacements in faults.items():
 text=original
 for old,new in replacements:
  assert text.count(old)==1,(name,old)
  text=text.replace(old,new)
 (out/('fault-'+name+'.v')).write_text(text)
PY
for fault in early bypass data;do
 iverilog -g2012 -s sdram_phase_tb -o "$out/fault-$fault.vvp" \
  tests/classic/sdram_phase_tb.sv tests/classic/sdram_phase_monitor.sv \
  rtl/amiga_clk.v "$out/fault-$fault.v" rtl/cpu_cache_new.v tests/classic/sim_lib/dpram.sv \
  > "$out/fault-$fault-build.log" 2>&1
 if vvp "$out/fault-$fault.vvp" > "$out/fault-$fault.log" 2>&1;then
  echo "FAIL SDRAM phase negative control unexpectedly passed: $fault" >&2;exit 1
 fi
 case "$fault" in
  early) reason='live row capture outside second fast edge/state0';;
  bypass) reason='live row bypasses p_act outside its capture window';;
  data) reason='registered address did not capture the observed row';;
 esac
 if ! grep -Fq "$reason" "$out/fault-$fault.log";then
  cat "$out/fault-$fault.log" >&2;exit 1
 fi
 printf 'PASS SDRAM phase negative control: %s rejected\n' "$fault"
done
sha256sum rtl/amiga_clk.v rtl/sdram_ctrl.v rtl/cpu_cache_new.v \
 tests/classic/sdram_phase_monitor.sv tests/classic/sdram_phase_tb.sv \
 tests/classic/prepare_sim.py tests/classic/sim_lib/dpram.sv > "$out/source.sha256"
printf 'SDRAM phase evidence: %s\n' "$out"
