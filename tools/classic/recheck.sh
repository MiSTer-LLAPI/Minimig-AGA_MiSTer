#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Reanalyse an existing fit with the current auditor. Never run map/fit or
# pre-flow scripts, and never describe the old fit as a fit of a new commit.
# Requires the original Quartus Version/Build/Edition in PATH and, if recorded,
# the same CLASSIC_BUILD_IMAGE_ID. Output is always a new, retained directory.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
cpu=${1:-}
case "$cpu" in
 fx68k|nuked|jtframe) ;;
 *) echo 'Usage: tools/classic/recheck.sh fx68k|nuked|jtframe prior-artifact-directory new-output-directory' >&2; exit 2;;
esac
if [[ $# != 3 ]]; then
 echo 'Usage: tools/classic/recheck.sh cpu prior-artifact-directory new-output-directory' >&2
 exit 2
fi
for cmd in quartus_sh quartus_sta quartus_asm python3 git; do
 command -v "$cmd" >/dev/null || { echo "Missing recheck dependency: $cmd (audit NOT run)" >&2; exit 127; }
done
artifact=$2
out=$3
python3 "$root/tools/classic/restore_project.py" "$root" "$artifact" "$out" "$cpu"
out=$(cd "$out" && pwd)
work=$out/project
stage=restored

finish() {
 local status=$?
 trap - EXIT
 set +e
 if ! python3 - "$out" "$cpu" "$status" "$stage" <<'PY'
import datetime, json, pathlib, shutil, sys
out, cpu, status, stage = sys.argv[1:]
out = pathlib.Path(out)
source = out/'project/output_files'
target = out/'reports/project'
if source.is_dir():
    for path in source.rglob('*'):
        if path.is_file() and not path.is_symlink() and path.suffix in {'.rpt', '.summary', '.json', '.tsv', '.sdc', '.txt'}:
            dest = target/path.relative_to(source)
            dest.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(str(path), str(dest))
provenance = json.loads((out/'recheck-provenance.json').read_text())
result = {'operation': 'timing_recheck_of_existing_fit', 'cpu': cpu,
          'exit_code': int(status), 'last_stage': stage, 'fit_rerun': False,
          'fit_source_commit': provenance['fit']['source_commit'],
          'auditor_source_commit': provenance['auditor']['source_commit'],
          'completed_utc': datetime.datetime.now(datetime.timezone.utc).isoformat(),
          'rbf_packaged': int(status) == 0 and stage == 'packaged',
          'hardware_validated': False, 'runtime_pll_modes_validated': False}
(out/'recheck-result.json').write_text(json.dumps(result, indent=2)+'\n')
PY
 then
  echo 'Could not preserve recheck evidence/result; candidate packaging rejected.' >&2
  if [[ $status == 0 ]]; then status=1; fi
 fi
 if [[ $status != 0 ]]; then
  rm -f -- "$out/AmigaClassic-$cpu.rbf" "$out/SHA256SUMS"
 fi
 printf 'Recheck project and evidence retained: %s\n' "$out" >&2
 exit "$status"
}
trap finish EXIT

export AMIGA_CLASSIC_CPU=$cpu
export TZ=UTC
cd "$work"
stage=timing_audit
quartus_sta -t tools/classic/timing.tcl AmigaClassic "$out/reports/classic-audit" 2>&1 | tee "$out/timing.log"
stage=timing_gate
python3 tools/classic/check_timing.py "$out/reports/classic-audit" "$out/timing-acceptance.json" | tee "$out/timing-gate.log"
python3 - "$out/timing-acceptance.json" "$cpu" <<'PY'
import json, pathlib, sys
result = json.loads(pathlib.Path(sys.argv[1]).read_text())
if result.get('accepted') is not True or result.get('cpu') != sys.argv[2]:
    raise SystemExit('Audit result does not accept the requested CPU; assembly blocked')
if pathlib.Path('output_files/AmigaClassic.rbf').exists():
    raise SystemExit('Unexpected programming image before assembly; packaging blocked')
PY

# This is the assembler invocation recorded in a real Quartus 17 compile log.
# It reads the fitted database/settings, without invoking the compilation flow
# or regenerating build_id.v. A missing/incompatible DB remains a hard failure.
stage=assemble
quartus_asm --read_settings_files=off --write_settings_files=off AmigaClassic -c AmigaClassic 2>&1 | tee "$out/assemble.log"
stage=package
test -s output_files/AmigaClassic.rbf
cp output_files/AmigaClassic.rbf "$out/AmigaClassic-$cpu.rbf"
if [[ -f build_id.v ]]; then cp build_id.v "$out/build_id.v"; fi
python3 - "$out" "$cpu" <<'PY'
import hashlib, pathlib, sys
out, cpu = pathlib.Path(sys.argv[1]), sys.argv[2]
name = 'AmigaClassic-' + cpu + '.rbf'
digest = hashlib.sha256((out/name).read_bytes()).hexdigest()
(out/'SHA256SUMS').write_text(digest+'  '+name+'\n')
PY
stage=packaged
printf 'Rechecked the original %s fit; static PAL timing passed. See recheck-provenance.json for separate fit/auditor identities.\n' "$cpu"
