#!/usr/bin/env bash
set -euo pipefail
repo_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
build_dir=$(mktemp -d "${TMPDIR:-/tmp}/amiga-classic-host.XXXXXX")
trap 'rm -rf "$build_dir"' EXIT
cd "$repo_dir"
iverilog -g2012 -s profile_tb -o "$build_dir/profile.vvp" \
  rtl/classic/classic_profile.sv tests/classic/profile_tb.sv
vvp "$build_dir/profile.vvp"
iverilog -g2012 -DAMIGA_CLASSIC -s host_bridge_tb -o "$build_dir/bridge.vvp" \
  tests/classic/host_bridge_tb.sv rtl/classic/classic_host.sv \
  rtl/classic/classic_profile.sv rtl/userio.v rtl/amiga_clk.v rtl/minimig_m68k_bridge.v
vvp "$build_dir/bridge.vvp"
# Stream complete images with different first/second-half contents. This is
# intentionally a longer test than the real-parser/bridge transaction fixture.
iverilog -g2012 -s host_tb -o "$build_dir/host.vvp" \
  rtl/classic/classic_host.sv rtl/classic/classic_profile.sv tests/classic/host_tb.sv
vvp "$build_dir/host.vvp"
