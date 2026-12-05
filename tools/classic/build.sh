#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Build a single Classic CPU in a fresh source/database directory. There is no
# publication step. Only a build passing check_timing.py receives an RBF here.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
cpu=${1:-}
case "$cpu" in
 fx68k|nuked|jtframe) ;;
 jt68k|jotego) echo 'Use jtframe for the Jotego timing variant (FX68K with the Classic phase adapter).' >&2; exit 2;;
 xm68k|xM68K) echo 'BLOCKED: xM68K public RTL is not available in this project.' >&2; exit 2;;
 *) echo 'Usage: tools/classic/build.sh fx68k|nuked|jtframe [new-output-directory]' >&2; exit 2;;
esac
for cmd in quartus_sh quartus_sta python3 git; do
 command -v "$cmd" >/dev/null || { echo "Missing required build dependency: $cmd (build NOT run)" >&2; exit 127; }
done

# Refuse reuse, including a previous successful RBF, to prevent stale artifacts.
out=${2:-"$root/output_files/classic-$cpu"}
mkdir -p "$(dirname "$out")"
if [[ -e "$out" ]]; then
 echo "Output directory already exists; choose a fresh directory: $out" >&2
 exit 2
fi
mkdir "$out"
out=$(cd "$out" && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/amiga-classic-$cpu.XXXXXX")
stage=dependencies

finish() {
 local status=$?
 trap - EXIT
 set +e
 mkdir -p "$out/reports"
 if [[ -d "$work/output_files" ]]; then
  python3 - "$work/output_files" "$out/reports" <<'PY'
import pathlib, shutil, sys
source, target = map(pathlib.Path, sys.argv[1:])
for path in source.rglob('*'):
    if path.is_file() and path.suffix in {'.rpt', '.summary', '.json', '.tsv', '.sdc', '.txt'}:
        dest = target / path.relative_to(source)
        dest.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(str(path), str(dest))
PY
 fi
 if [[ ${CLASSIC_ARCHIVE_PROJECT:-0} == 1 && -d "$work/db" ]]; then
  if ! python3 "$work/tools/classic/archive_project.py" "$work" "$out" "$cpu" "$stage" > "$out/archive.log" 2>&1; then
   echo 'Quartus database checkpoint could not be saved; see archive.log.' >&2
  fi
 fi
 python3 - "$out" "$cpu" "$status" "$stage" <<'PY'
import datetime, json, pathlib, sys
out, cpu, status, stage = sys.argv[1:]
result = {'cpu': cpu, 'exit_code': int(status), 'last_stage': stage,
          'completed_utc': datetime.datetime.now(datetime.timezone.utc).isoformat(),
          'rbf_packaged': int(status) == 0 and stage == 'packaged',
          'project_archive_created': (pathlib.Path(out)/'quartus-project.tar.gz').is_file(),
          'hardware_validated': False, 'runtime_pll_modes_validated': False}
(pathlib.Path(out) / 'build-result.json').write_text(json.dumps(result, indent=2)+'\n')
PY
 if [[ ${CLASSIC_KEEP_WORK:-0} == 1 ]]; then
  printf 'Quartus work directory retained: %s\n' "$work" >&2
 else
  rm -rf -- "$work"
 fi
 exit "$status"
}
trap finish EXIT

stage=source_snapshot
python3 "$root/tools/classic/stage.py" "$root" "$work" "$out" "$cpu"
export AMIGA_CLASSIC_CPU=$cpu
export TZ=UTC
python3 --version 2>&1 | tee "$out/python-version.txt"
quartus_sh --version | tee "$out/quartus-version.txt"

cd "$work"
stage=compile
quartus_sh --flow compile AmigaClassic 2>&1 | tee "$out/compile.log"
stage=timing_audit
quartus_sta -t tools/classic/timing.tcl AmigaClassic output_files/classic-audit 2>&1 | tee "$out/timing.log"
stage=timing_gate
python3 tools/classic/check_timing.py output_files/classic-audit "$out/timing-acceptance.json" | tee "$out/timing-gate.log"

stage=package
test -s output_files/AmigaClassic.rbf
cp output_files/AmigaClassic.rbf "$out/AmigaClassic-$cpu.rbf"
if [[ -f build_id.v ]]; then cp build_id.v "$out/build_id.v"; fi
(cd "$out" && sha256sum "AmigaClassic-$cpu.rbf" > SHA256SUMS)
stage=packaged
printf 'Built %s; static PAL timing passed. Hardware and runtime PLL modes remain unvalidated.\n' "$out/AmigaClassic-$cpu.rbf"
