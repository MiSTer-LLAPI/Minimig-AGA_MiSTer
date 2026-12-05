#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
set -euo pipefail
repo_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
build_dir=$(mktemp -d "${TMPDIR:-/tmp}/amiga-classic-nuked-bridge.XXXXXX")
trap 'rm -rf "$build_dir"' EXIT
iverilog -g2012 -s nuked_bridge_tb -o "$build_dir/nuked_bridge.vvp" \
  "$repo_dir/tests/classic/nuked_bridge_tb.sv" \
  "$repo_dir/rtl/amiga_clk.v" "$repo_dir/rtl/minimig_m68k_bridge.v" \
  "$repo_dir/rtl/classic/nuked_adapter.sv" "$repo_dir/rtl/classic/nuked/68k.v"
cd "$repo_dir/rtl/classic/nuked"
# The production phase is ~c3. Diagnostic negative control:
# NUKED_BRIDGE_PHASE=0 bash tests/classic/nuked_bridge_test.sh
vvp "$build_dir/nuked_bridge.vvp" "+PHASE=${NUKED_BRIDGE_PHASE:-2}"
