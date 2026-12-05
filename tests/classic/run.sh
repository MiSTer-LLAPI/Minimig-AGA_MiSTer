#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Functional suites. Full-system boots and Verilator elaboration are separate
# commands, so CI can run their CPU variants in parallel.
set -euo pipefail
cd "$(dirname "$0")/../.."
for cmd in iverilog vvp python3; do
 command -v "$cmd" >/dev/null || { echo "Missing test dependency: $cmd" >&2; exit 2; }
done
out=${CLASSIC_TEST_DIR:-$(mktemp -d "${TMPDIR:-/tmp}/amiga-classic-tests.XXXXXX")}
mkdir -p "$out"
out=$(cd "$out" && pwd)
run() {
 local name=$1
 shift
 echo "Running $name..."
 if "$@" >"$out/$name.log" 2>&1; then
  echo "PASS suite: $name"
 else
  cat "$out/$name.log"
  echo "FAIL suite: $name (logs: $out)" >&2
  exit 1
 fi
}
run baseline bash tests/classic/baseline_test.sh
run host bash tests/classic/host_test.sh
run floppy bash tests/classic/floppy_test.sh
run blitter_address bash tests/classic/blitter_address_test.sh
run sdram_phase bash tests/classic/sdram_phase_test.sh
run ide bash tests/classic/ide_test.sh
run keyboard_mouse bash tests/classic/input_bridge.sh
run controllers bash tests/classic/controllers.sh
run quadrature bash tests/classic/quadrature.sh
run nuked_adapter bash tests/classic/nuked_test.sh
run nuked_bridge bash tests/classic/nuked_bridge_test.sh
# Preserve the direct-connection counterexample; the separate adapter suite
# must prove nominal chip phases and recovery boundaries with the real CPU.
run jotego_characterization bash tests/classic/jotego_characterization.sh
run existing_controller_regression bash tests/controllers/run.sh
printf 'PASS all functional suites. Logs: %s\n' "$out"
