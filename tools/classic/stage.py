#!/usr/bin/env python3
"""Snapshot tracked and unignored source without reusing Quartus databases."""
import datetime
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys


def stage(root, work, out, cpu):
    root, work, out = (Path(p).resolve() for p in (root, work, out))
    if cpu not in ('fx68k', 'nuked', 'jtframe'):
        raise ValueError('Only fx68k, nuked and jtframe have buildable Classic targets')
    if work == root or root in work.parents or any(work.iterdir()):
        raise ValueError('Staging requires an empty directory outside the source tree')

    def git(*args):
        # Docker's build user may differ from the checkout owner. Trust only
        # this explicitly supplied source directory, without global Git edits.
        return subprocess.check_output(['git', '-c', 'safe.directory='+str(root), '-C', str(root), *args])

    paths = sorted(set(git('ls-files', '-z', '--cached', '--others', '--exclude-standard').split(b'\0')) - {b''})
    excluded = {'.git', 'db', 'incremental_db', 'output_files', 'test-build', '__pycache__'}
    files = []
    for raw in paths:
        rel = Path(os.fsdecode(raw))
        if rel.is_absolute() or '..' in rel.parts:
            raise ValueError('Unexpected source path: '+str(rel))
        src = root / rel
        if any(part in excluded for part in rel.parts) or out == src or out in src.parents:
            continue
        # A tracked deletion is part of the working tree; do not resurrect it.
        if not src.exists():
            continue
        if src.is_symlink() or not src.is_file():
            raise ValueError('Source snapshot requires regular files: '+str(rel))
        data = src.read_bytes()
        dst = work / rel
        dst.parent.mkdir(parents=True, exist_ok=True)
        dst.write_bytes(data)
        # Quartus 17 SDK ships Python 3.5, before shutil accepts PathLike.
        shutil.copymode(str(src), str(dst))
        files.append({'path': str(rel), 'sha256': hashlib.sha256(data).hexdigest()})
    for name in ('AmigaClassic.qpf', 'AmigaClassic.qsf', 'classic.qip', 'tools/classic/timing.tcl'):
        if not (work / name).is_file():
            raise ValueError('Required source is missing: '+name)
    # Do not change the user's QSF. Audit every operating condition as well as
    # requesting Quartus's native multicorner report in this isolated copy.
    with (work / 'AmigaClassic.qsf').open('a') as f:
        f.write('\n# Amiga Classic build gate: analyse all fitted device corners.\n')
        f.write('set_global_assignment -name TIMEQUEST_MULTICORNER_ANALYSIS ON\n')
    source = {'cpu': cpu, 'source_commit': git('rev-parse', 'HEAD').decode().strip(),
              'working_tree_changed': bool(git('status', '--porcelain', '--untracked-files=normal')),
              'created_utc': datetime.datetime.now(datetime.timezone.utc).isoformat(),
              'build_image': os.environ.get('CLASSIC_BUILD_IMAGE', ''),
              'build_image_id': os.environ.get('CLASSIC_BUILD_IMAGE_ID', ''),
              'isolated_qsf_override': 'TIMEQUEST_MULTICORNER_ANALYSIS ON',
              'staged_qsf_sha256': hashlib.sha256((work/'AmigaClassic.qsf').read_bytes()).hexdigest(),
              'files': files}
    (out / 'source-manifest.json').write_text(json.dumps(source, indent=2)+'\n')
    print('Staged %d source files for %s; no old Quartus database reused.' % (len(files), cpu))


if __name__ == '__main__':
    if len(sys.argv) != 5:
        raise SystemExit('Usage: stage.py source-root empty-work-dir output-dir fx68k|nuked|jtframe')
    stage(*sys.argv[1:])
