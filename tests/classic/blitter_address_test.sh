#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
out=${BLITTER_ADDRESS_BUILD:-$(mktemp -d "${TMPDIR:-/tmp}/amiga-classic-blitter-address.XXXXXX")}
mkdir -p "$out"
python3 - "$out" <<'PY'
from pathlib import Path
import sys
out=Path(sys.argv[1])
# The reference uses the unchanged upstream address expression, with the
# entire real Agnus arbitration and blitter controller around it. No FSM,
# pointer contents, request or grant is replaced by a testbench assumption.
for source, old, new, child_old, child_new in (
    ('agnus.v','module agnus\n','module agnus_address_reference\n',
     'agnus_blitter bl1','agnus_blitter_address_reference bl1'),
    ('agnus_blitter.v','module agnus_blitter\n','module agnus_blitter_address_reference\n',
     'agnus_blitter_adrgen address_generator_1','agnus_blitter_adrgen_address_reference address_generator_1'),
    ('agnus_blitter_adrgen.v','module agnus_blitter_adrgen\n','module agnus_blitter_adrgen_address_reference\n',
     '`ifdef AMIGA_CLASSIC','`ifdef CLASSIC_ADDRESS_REFERENCE_NEVER_DEFINED')):
    text=(Path('rtl')/source).read_text()
    assert text.count(old)==1 and text.count(child_old)==1, source
    (out/('reference_'+source)).write_text(text.replace(old,new).replace(child_old,child_new))
PY
mapfile -t agnus_sources < <(sed -n 's/^.*qip_path) \([^ ]*\).*$/rtl\/\1/p' rtl/agnus.qip)
iverilog -g2012 -DAMIGA_CLASSIC -s blitter_address_tb -o "$out/test.vvp" \
 tests/classic/blitter_address_tb.sv rtl/amiga_clk.v "${agnus_sources[@]}" \
 "$out/reference_agnus.v" "$out/reference_agnus_blitter.v" "$out/reference_agnus_blitter_adrgen.v"
vvp "$out/test.vvp" | tee "$out/run.log"
printf 'Blitter address evidence: %s\n' "$out"
