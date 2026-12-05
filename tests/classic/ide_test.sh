#!/usr/bin/env bash
set -euo pipefail
repo_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
build_dir=$(mktemp -d "${TMPDIR:-/tmp}/amiga-classic-ide.XXXXXX")
trap 'rm -rf "$build_dir"' EXIT
iverilog -g2012 -s ide_geometry_tb -o "$build_dir/geometry.vvp" \
  "$repo_dir/tests/classic/ide_geometry_tb.sv" \
  "$repo_dir/rtl/classic/ide/classic_ide_host.sv"
vvp "$build_dir/geometry.vvp"
iverilog -g2012 -s ide_host_tb -o "$build_dir/ide.vvp" \
  "$repo_dir/tests/classic/ide_host_tb.sv" \
  "$repo_dir/rtl/classic/ide/classic_ide_host.sv" \
  "$repo_dir/rtl/ide.v" \
  "$repo_dir/rtl/sim/system/sim_lib/dpram.sv"
vvp "$build_dir/ide.vvp"
