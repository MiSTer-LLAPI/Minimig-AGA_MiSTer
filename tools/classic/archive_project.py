#!/usr/bin/env python3
"""Preserve a Quartus source/database checkpoint without programming files."""
import hashlib
import json
import os
from pathlib import Path
import sys
import tarfile


def archive_project(work, out, cpu, stage):
    work, out = Path(work).resolve(), Path(out).resolve()
    if work == out or work in out.parents:
        raise ValueError('Archive output must be outside the Quartus project')
    if not (work/'db').is_dir() or not (out/'source-manifest.json').is_file():
        raise ValueError('Quartus database and source manifest are required')
    target = out/'quartus-project.tar.gz'
    temporary = out/'quartus-project.tar.gz.partial'
    if target.exists() or temporary.exists():
        raise ValueError('Refusing to overwrite an existing checkpoint')
    metadata = {'schema': 1, 'cpu': cpu, 'stage': stage,
                'original_work_directory': str(work),
                'programming_files_included': False,
                'timing_acceptance_implied': False}
    (out/'project-archive.json').write_text(json.dumps(metadata, indent=2)+'\n')

    def keep(info):
        # A failed timing audit must not expose an unchecked programming
        # image through the diagnostic archive. Keep source and databases.
        if Path(info.name).suffix.lower() in ('.rbf', '.sof', '.pof', '.jic', '.svf'):
            return None
        return info

    try:
        # Convert Paths explicitly: the Quartus 17 image uses Python 3.5.
        with tarfile.open(str(temporary), 'w:gz') as archive:
            archive.add(str(work), arcname='project', filter=keep)
            for name in ('source-manifest.json', 'quartus-version.txt',
                         'python-version.txt', 'project-archive.json'):
                if (out/name).is_file():
                    archive.add(str(out/name), arcname=name)
        os.replace(str(temporary), str(target))
    except Exception:
        if temporary.exists():
            temporary.unlink()
        raise
    digest = hashlib.sha256()
    with target.open('rb') as stream:
        for chunk in iter(lambda: stream.read(1024*1024), b''):
            digest.update(chunk)
    (out/'PROJECT_SHA256SUMS').write_text(digest.hexdigest()+'  '+target.name+'\n')
    print('Saved Quartus source/database checkpoint: %d bytes; no programming files.' % target.stat().st_size)


if __name__ == '__main__':
    if len(sys.argv) != 5:
        raise SystemExit('Usage: archive_project.py work-directory output-directory cpu stage')
    archive_project(*sys.argv[1:])
