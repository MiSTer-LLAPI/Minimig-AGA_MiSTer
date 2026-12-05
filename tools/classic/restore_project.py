#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Validate and restore a fitted checkpoint for analysis, never for a new fit.

Compatible with the Quartus 17 image's Python 3.5. The source manifest always
remains the original fit's manifest; recheck-provenance.json describes the new
auditor separately. No Quartus compile, map, fit or assembler is run here.
"""
import datetime
import hashlib
import json
import os
from pathlib import Path, PurePosixPath
import re
import shutil
import subprocess
import sys
import tarfile


CPUS = ('fx68k', 'nuked', 'jtframe')
ANALYSIS_FILES = ('tools/classic/timing.tcl', 'tools/classic/check_timing.py',
                  'tools/classic/platform_clock_inventory.tcl')
RUNNER_FILES = ('tools/classic/recheck.sh', 'tools/classic/restore_project.py')
PROGRAMMING_SUFFIXES = {'.rbf', '.sof', '.pof', '.jic', '.svf'}
INPUT_SUFFIXES = {
    '.v', '.sv', '.vh', '.svh', '.vhd', '.vhdl', '.qsf', '.qip', '.qpf',
    '.sdc', '.tcl', '.mif', '.mem', '.hex', '.ver', '.bin', '.dat', '.coe',
    '.qsys', '.sopcinfo', '.sip', '.ip', '.qdb', '.qxp', '.edf', '.edif',
    '.vqm', '.vho', '.inc', '.raw',
}
EXCLUDED_PARTS = {'.git', 'db', 'incremental_db', 'output_files', 'test-build', '__pycache__'}
QSF_OVERRIDE = (b'\n# Amiga Classic build gate: analyse all fitted device corners.\n'
                b'set_global_assignment -name TIMEQUEST_MULTICORNER_ANALYSIS ON\n')
ARCHIVE_TOP_FILES = {'source-manifest.json', 'quartus-version.txt',
                     'python-version.txt', 'project-archive.json'}
MAX_ARCHIVE_BYTES = 8 * 1024 * 1024 * 1024
MAX_ARCHIVE_MEMBERS = 100000


def sha256_bytes(data):
    return hashlib.sha256(data).hexdigest()


def sha256_stream(stream):
    digest = hashlib.sha256()
    for chunk in iter(lambda: stream.read(1024 * 1024), b''):
        digest.update(chunk)
    return digest.hexdigest()


def regular_bytes(path):
    if path.is_symlink() or not path.is_file():
        raise ValueError('Required regular file is missing: ' + str(path))
    return path.read_bytes()


def relative_name(name):
    if not isinstance(name, str) or not name or '\\' in name or '\0' in name:
        raise ValueError('Invalid relative path: ' + repr(name))
    path = PurePosixPath(name)
    if path.is_absolute() or '..' in path.parts or str(path) != name or name == '.':
        raise ValueError('Unsafe/non-canonical relative path: ' + repr(name))
    return path


def protected_input(name):
    # This is deliberately a conservative superset of the active QIP graph:
    # even unused HDL must match. Unknown files below rtl/ and sys/ are also
    # immutable, including microcode/include files without a known extension.
    if name in ANALYSIS_FILES:
        return False
    path = relative_name(name)
    return path.parts[0] in ('rtl', 'sys') or path.suffix.lower() in INPUT_SUFFIXES


def manifest_files(manifest):
    records = manifest.get('files')
    if not isinstance(records, list):
        raise ValueError('Source manifest has no file list')
    result = {}
    for item in records:
        name, digest = item['path'], item['sha256']
        relative_name(name)
        if name in result or not re.match(r'^[0-9a-f]{64}$', digest):
            raise ValueError('Duplicate/invalid source hash: ' + name)
        result[name] = digest
    for name in ('AmigaClassic.qpf', 'AmigaClassic.qsf', 'classic.qip',
                 'tools/classic/timing.tcl', 'tools/classic/check_timing.py'):
        if name not in result:
            raise ValueError('Source manifest lacks ' + name)
    return result


def git(root, *args):
    return subprocess.check_output(['git', '-c', 'safe.directory=' + str(root),
                                    '-C', str(root)] + list(args))


def checkout_inputs(root):
    paths = sorted(set(git(root, 'ls-files', '-z', '--cached', '--others',
                           '--exclude-standard').split(b'\0')) - {b''})
    result = {}
    for raw in paths:
        name = os.fsdecode(raw)
        path = relative_name(name)
        if any(part in EXCLUDED_PARTS for part in path.parts) or not protected_input(name):
            continue
        source = root / name
        if source.is_symlink():
            raise ValueError('Synthesis input is a symlink: ' + name)
        if not source.exists():
            continue  # A tracked deletion must differ from the old manifest.
        if not source.is_file():
            raise ValueError('Synthesis input is not a regular file: ' + name)
        with source.open('rb') as stream:
            result[name] = sha256_stream(stream)
    return result


def version_line(data):
    text = data.decode('utf-8', errors='strict')
    versions = [line.strip()[8:] for line in text.splitlines()
                if line.strip().startswith('Version ')]
    if len(versions) != 1 or not versions[0].startswith('17.0.'):
        raise ValueError('Expected one Quartus 17.0 Version/Build/Edition record')
    return versions[0]


def toolchain(manifest, old_version):
    expected = version_line(old_version)
    versions = {}
    for command in ('quartus_sh', 'quartus_sta', 'quartus_asm'):
        data = subprocess.check_output([command, '--version'], stderr=subprocess.STDOUT)
        if version_line(data) != expected:
            raise ValueError(command + ' does not match the fitted Quartus Version/Build/Edition')
        versions[command] = data
    old_image = manifest.get('build_image_id', '')
    current_image = os.environ.get('CLASSIC_BUILD_IMAGE_ID', '')
    if old_image and old_image != current_image:
        raise ValueError('CLASSIC_BUILD_IMAGE_ID must match the original fit: ' + old_image)
    return versions


def checked_members(archive):
    members = {}
    total = 0
    for info in archive:
        name = info.name.rstrip('/') if info.isdir() else info.name
        path = relative_name(name)
        if path.parts[0] != 'project' and name not in ARCHIVE_TOP_FILES:
            raise ValueError('Unexpected archive member: ' + name)
        if info.type not in (tarfile.REGTYPE, tarfile.AREGTYPE, tarfile.DIRTYPE):
            raise ValueError('Archive links/devices/special files are forbidden: ' + name)
        if name in members or (name == 'project' and not info.isdir()):
            raise ValueError('Duplicate/invalid archive member: ' + name)
        if name in ARCHIVE_TOP_FILES and not info.isfile():
            raise ValueError('Archive metadata must be regular files: ' + name)
        if path.suffix.lower() in PROGRAMMING_SUFFIXES:
            raise ValueError('Checkpoint contains an unchecked programming file: ' + name)
        if '.git' in path.parts or info.size < 0:
            raise ValueError('Unexpected archive path/size: ' + name)
        total += info.size
        members[name] = info
        if len(members) > MAX_ARCHIVE_MEMBERS or total > MAX_ARCHIVE_BYTES:
            raise ValueError('Checkpoint exceeds supported restoration limits')
    for name in members:
        for parent in PurePosixPath(name).parents:
            ancestor = members.get(str(parent))
            if ancestor is not None and not ancestor.isdir():
                raise ValueError('Archive file used as a parent directory: ' + str(parent))
    return members


def archive_bytes(archive, members, name):
    member = members.get(name)
    if member is None or not member.isfile():
        raise ValueError('Checkpoint lacks required file: ' + name)
    with archive.extractfile(member) as stream:
        return stream.read()


def verify_project(archive, members, manifest, sources, expected_version, source_qsf):
    if manifest.get('isolated_qsf_override') != 'TIMEQUEST_MULTICORNER_ANALYSIS ON':
        raise ValueError('Unknown isolated QSF override')
    if sha256_bytes(source_qsf) != sources['AmigaClassic.qsf']:
        raise ValueError('Original source QSF checksum differs from the manifest')
    staged_qsf = source_qsf + QSF_OVERRIDE
    if sha256_bytes(staged_qsf) != manifest.get('staged_qsf_sha256'):
        raise ValueError('Reconstructed staged QSF checksum differs from the manifest')
    qsf = archive_bytes(archive, members, 'project/AmigaClassic.qsf')
    qsf_proof = {'source_sha256': sha256_bytes(source_qsf),
                 'staged_sha256': sha256_bytes(staged_qsf),
                 'fitted_sha256': sha256_bytes(qsf), 'transformation': 'none'}
    if qsf != staged_qsf:
        # Observed byte-for-byte in both cf8cdac fitted checkpoints. Quartus
        # 17.0.2 Lite updates its metadata and removes the earlier OFF that
        # was already shadowed by stage.py's final ON. Do not ignore arbitrary
        # QSF lines or rewrite the fitted file: permit only this exact delta.
        old_version = b'set_global_assignment -name LAST_QUARTUS_VERSION "17.0.2 Standard Edition"\n'
        new_version = b'set_global_assignment -name LAST_QUARTUS_VERSION "17.0.2 Lite Edition"\n'
        redundant_off = b'set_global_assignment -name TIMEQUEST_MULTICORNER_ANALYSIS OFF\n'
        rewrite_known = (expected_version == '17.0.2 Build 602 07/19/2017 SJ Lite Edition' and
                         staged_qsf.count(old_version) == 1 and
                         staged_qsf.count(redundant_off) == 1 and qsf.endswith(QSF_OVERRIDE))
        normalized = staged_qsf.replace(old_version, new_version, 1).replace(redundant_off, b'', 1)
        if not rewrite_known or qsf != normalized:
            raise ValueError('Staged QSF checksum differs; fitted file is not the documented Quartus rewrite')
        qsf_proof['transformation'] = 'quartus_17_0_2_build_602_standard_to_lite_metadata_and_shadowed_multicorner_off_removal'
    source_members = []
    for name, digest in sources.items():
        # The archiver intentionally removes checked-in old RBFs as well as
        # newly generated programming files. They are never synthesis inputs.
        if PurePosixPath(name).suffix.lower() in PROGRAMMING_SUFFIXES or name == 'AmigaClassic.qsf':
            continue
        member = members.get('project/' + name)
        if member is None or not member.isfile():
            raise ValueError('Archived source is missing: ' + name)
        source_members.append((member.offset_data, name, digest, member))
    # Gzip seeks backwards by decompressing again. Physical archive order
    # avoids repeatedly reading a large fitted DB to reach source files.
    for unused_offset, name, digest, member in sorted(source_members):
        with archive.extractfile(member) as stream:
            actual = sha256_stream(stream)
        if actual != digest:
            raise ValueError('Archived source checksum differs from manifest: ' + name)
    summary = archive_bytes(archive, members, 'project/output_files/AmigaClassic.fit.summary')
    text = summary.decode('latin1')
    if not re.search(r'^Fitter Status\s*:\s*Successful\b', text, re.MULTILINE):
        raise ValueError('Checkpoint does not contain a successful fit')
    if not re.search(r'^Device\s*:\s*5CSEBA6U23I7\s*$', text, re.MULTILINE):
        raise ValueError('Checkpoint is for a different FPGA device')
    fit_versions = re.findall(r'^Quartus Prime Version\s*:\s*([^\r\n]+)', text, re.MULTILINE)
    if fit_versions != [expected_version]:
        raise ValueError('Fitter report and archived Quartus version differ')
    if not any(name.startswith('project/db/') and info.isfile() and info.size
               for name, info in members.items()):
        raise ValueError('Checkpoint has no non-empty Quartus database')
    return qsf_proof


def extract_checked(archive, members, output):
    # Deliberately do not use extractall, even after validation. Only new
    # regular files/directories are created; uid/gid, links and special modes
    # from the archive are never applied.
    for name, info in sorted(members.items(), key=lambda item: item[1].offset):
        target = output / name
        if info.isdir():
            target.mkdir(parents=True, exist_ok=True)
        else:
            target.parent.mkdir(parents=True, exist_ok=True)
            with archive.extractfile(info) as source, target.open('xb') as dest:
                shutil.copyfileobj(source, dest, length=1024 * 1024)
            os.chmod(str(target), 0o755 if info.mode & 0o111 else 0o644)


def restore(root, artifact, output, cpu):
    root, artifact = Path(root).resolve(), Path(artifact).resolve()
    output = Path(os.path.abspath(os.path.expanduser(str(output))))
    if cpu not in CPUS:
        raise ValueError('Unsupported Classic CPU: ' + cpu)
    if os.path.lexists(str(output)):
        raise ValueError('Output already exists; choose a fresh directory: ' + str(output))
    metadata_bytes = regular_bytes(artifact / 'project-archive.json')
    manifest_bytes = regular_bytes(artifact / 'source-manifest.json')
    old_version = regular_bytes(artifact / 'quartus-version.txt')
    metadata = json.loads(metadata_bytes.decode('utf-8'))
    manifest = json.loads(manifest_bytes.decode('utf-8'))
    if metadata.get('schema') != 1 or metadata.get('cpu') != cpu or manifest.get('cpu') != cpu:
        raise ValueError('Checkpoint schema/CPU does not match the requested target')
    if metadata.get('programming_files_included') is not False:
        raise ValueError('Checkpoint must explicitly omit programming files')
    if not re.match(r'^(?:[0-9a-f]{40}|[0-9a-f]{64})$', manifest.get('source_commit', '')):
        raise ValueError('Checkpoint has no valid original fit commit')
    sources = manifest_files(manifest)
    expected = {name: digest for name, digest in sources.items() if protected_input(name)}
    current = checkout_inputs(root)
    changed = sorted(name for name in set(expected) | set(current)
                     if expected.get(name) != current.get(name))
    if changed:
        raise ValueError('Synthesis inputs differ; a new fit is required: ' + ', '.join(changed[:20]))
    new_scripts = {name: regular_bytes(root / name) for name in ANALYSIS_FILES + RUNNER_FILES}
    versions = toolchain(manifest, old_version)
    checksum = regular_bytes(artifact / 'PROJECT_SHA256SUMS').decode('ascii').strip()
    match = re.match(r'^([0-9a-f]{64})  quartus-project\.tar\.gz$', checksum)
    if match is None:
        raise ValueError('Malformed PROJECT_SHA256SUMS')
    archive_path = artifact / 'quartus-project.tar.gz'
    if archive_path.is_symlink() or not archive_path.is_file():
        raise ValueError('Checkpoint archive must be a regular file')
    created = False
    try:
        with archive_path.open('rb') as archive_stream:
            digest = sha256_stream(archive_stream)
            if digest != match.group(1):
                raise ValueError('Quartus checkpoint SHA-256 mismatch')
            archive_stream.seek(0)
            with tarfile.open(fileobj=archive_stream, mode='r:gz') as archive:
                members = checked_members(archive)
                metadata_files = (('source-manifest.json', manifest_bytes),
                                  ('project-archive.json', metadata_bytes),
                                  ('quartus-version.txt', old_version))
                for name, data in metadata_files:
                    if name not in members or not members[name].isfile():
                        raise ValueError('Checkpoint lacks required metadata: ' + name)
                for name, data in sorted(metadata_files, key=lambda item: members[item[0]].offset):
                    if archive_bytes(archive, members, name) != data:
                        raise ValueError('Archive/external metadata differs: ' + name)
                qsf_proof = verify_project(archive, members, manifest, sources, version_line(old_version),
                                           regular_bytes(root / 'AmigaClassic.qsf'))
                output.parent.mkdir(parents=True, exist_ok=True)
                output.mkdir()  # Never replace an existing directory or symlink.
                created = True
                extract_checked(archive, members, output)
        # Keep the original bytes and commit. Only these analysis scripts
        # are replaced; the archived source, SDC, QSF, DB and build_id remain.
        fit_auditor = output / 'fit-auditor'
        fit_auditor.mkdir()
        for name in ANALYSIS_FILES:
            source = output / 'project' / name
            if source.is_file():
                shutil.copy2(str(source), str(fit_auditor / Path(name).name))
            source.write_bytes(new_scripts[name])
        (output / 'fit-quartus-version.txt').write_bytes(old_version)
        for command, data in versions.items():
            (output / (command + '-version.txt')).write_bytes(data)
        (output / 'PROJECT_SHA256SUMS').write_text(checksum + '\n')
        provenance = {
            'schema': 1, 'operation': 'timing_recheck_of_existing_fit', 'cpu': cpu,
            'created_utc': datetime.datetime.now(datetime.timezone.utc).isoformat(),
            'fit': {
                'source_commit': manifest['source_commit'],
                'working_tree_changed': manifest.get('working_tree_changed'),
                'source_manifest_sha256': sha256_bytes(manifest_bytes),
                'checkpoint_sha256': digest, 'archive_metadata': metadata,
                'quartus_version': version_line(old_version),
                'build_image': manifest.get('build_image', ''),
                'build_image_id': manifest.get('build_image_id', ''),
                'qsf_identity': qsf_proof,
                'build_id_v_sha256': (sha256_bytes((output / 'project/build_id.v').read_bytes())
                                      if (output / 'project/build_id.v').is_file() else None),
            },
            'auditor': {
                'source_commit': git(root, 'rev-parse', 'HEAD').decode().strip(),
                'working_tree_changed': bool(git(root, 'status', '--porcelain', '--untracked-files=normal')),
                'files': [{'path': name, 'sha256': sha256_bytes(new_scripts[name])}
                          for name in ANALYSIS_FILES + RUNNER_FILES],
                'replaced_project_files': list(ANALYSIS_FILES),
            },
            'verified_synthesis_inputs': [{'path': name, 'sha256': expected[name]}
                                          for name in sorted(expected)],
            'fit_rerun': False, 'timing_acceptance_implied': False,
            'hardware_validated': False, 'runtime_pll_modes_validated': False,
        }
        (output / 'recheck-provenance.json').write_text(json.dumps(provenance, indent=2) + '\n')
    except Exception:
        if created:
            shutil.rmtree(str(output))
        raise
    print('Restored %s fit from %s; %d synthesis inputs verified; no fitting run.' %
          (cpu, manifest['source_commit'], len(expected)))
    return provenance


def main():
    if len(sys.argv) != 5:
        raise SystemExit('Usage: restore_project.py source-root artifact-directory new-output-directory cpu')
    try:
        restore(*sys.argv[1:])
    except (OSError, ValueError, KeyError, TypeError, tarfile.TarError,
            subprocess.CalledProcessError) as error:
        print('Checkpoint restore rejected: ' + str(error), file=sys.stderr)
        return 2
    return 0


if __name__ == '__main__':
    sys.exit(main())
