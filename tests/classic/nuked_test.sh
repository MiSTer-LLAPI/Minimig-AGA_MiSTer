#!/usr/bin/env bash
set -euo pipefail
repo_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
build_dir=$(mktemp -d "${TMPDIR:-/tmp}/amiga-classic-nuked.XXXXXX")
trap 'rm -rf "$build_dir"' EXIT
iverilog -g2012 -s nuked_tb -o "$build_dir/nuked.vvp" \
  "$repo_dir/tests/classic/nuked_tb.sv" \
  "$repo_dir/rtl/classic/nuked_adapter.sv" \
  "$repo_dir/rtl/classic/nuked/68k.v"
cd "$repo_dir/rtl/classic/nuked"
vvp "$build_dir/nuked.vvp"
