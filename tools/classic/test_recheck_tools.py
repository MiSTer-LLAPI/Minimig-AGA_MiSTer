#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Checkpoint safety and orchestration fixtures. NO REAL QUARTUS IS RUN."""
import copy
import hashlib
import importlib.util
import io
import json
import os
from pathlib import Path
import shutil
import subprocess
import tarfile
import tempfile
import unittest
from unittest import mock

REPO = Path(__file__).resolve().parents[2]
VERSION = '17.0.2 Build 602 07/19/2017 SJ Lite Edition'


def load_module(name, path):
    spec = importlib.util.spec_from_file_location(name, str(path))
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


restore = load_module('classic_restore', REPO/'tools/classic/restore_project.py')
stage = load_module('classic_stage', REPO/'tools/classic/stage.py')
archiver = load_module('classic_archive', REPO/'tools/classic/archive_project.py')


class RestoreFixtures(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.base_tmp = tempfile.TemporaryDirectory(prefix='classic-recheck-fixture-base-')
        base = cls.base = Path(cls.base_tmp.name)
        root, artifact, work = base/'source', base/'artifact', base/'fit-work'
        root.mkdir(); artifact.mkdir(); work.mkdir()
        files = {
            'AmigaClassic.qpf': 'PROJECT_REVISION = "AmigaClassic"\n',
            'AmigaClassic.qsf': ('set_global_assignment -name TOP_LEVEL_ENTITY top\n'
                                'set_global_assignment -name LAST_QUARTUS_VERSION "17.0.2 Standard Edition"\n'
                                'set_global_assignment -name TIMEQUEST_MULTICORNER_ANALYSIS OFF\n'),
            'classic.qip': 'set_global_assignment -name VERILOG_FILE rtl/top.v\n',
            'rtl/top.v': 'module top; endmodule\n',
            'rtl/ucode.mem': '0123\n',
            'rtl/microcode_without_extension': '4567\n',
            'sys/sys.tcl': '# Fitted platform settings\n',
            'sys/sys.sdc': 'create_clock -period 20 [get_ports FPGA_CLK2_50]\n',
            'README.md': 'fixture only\n',
            'releases/old.rbf': 'Old image must be excluded\n',
            'tools/classic/timing.tcl': '# Original collector fixture\n',
            'tools/classic/platform_clock_inventory.tcl': '# Original inventory fixture\n',
            'tools/classic/check_timing.py':
                'import json, os, pathlib, sys\n'
                'r={"cpu":os.environ["AMIGA_CLASSIC_CPU"], "accepted":os.environ.get("FAKE_GATE_REJECT")!="1"}\n'
                'pathlib.Path(sys.argv[2]).write_text(json.dumps(r))\n'
                'print(json.dumps(r))\n'
                'sys.exit(0 if r["accepted"] else 1)\n',
        }
        for name, value in files.items():
            p=root/name; p.parent.mkdir(parents=True, exist_ok=True); p.write_text(value)
        for name in restore.RUNNER_FILES:
            shutil.copy2(str(REPO/name), str(root/name))
        subprocess.check_call(['git','init','-q',str(root)])
        subprocess.check_call(['git','-C',str(root),'add','.'])
        subprocess.check_call(['git','-C',str(root),'-c','user.name=Fixture','-c','user.email=fixture@example.invalid',
                               'commit','-qm','Fixture fit sources'])
        with mock.patch.dict(os.environ, {'CLASSIC_BUILD_IMAGE_ID':'fixture-image', 'CLASSIC_BUILD_IMAGE':'fixture-tag'}):
            stage.stage(root,work,artifact,'fx68k')
        (work/'db').mkdir(); (work/'db/AmigaClassic.fit.sample').write_bytes(b'FICTIONAL FIT DATABASE')
        (work/'output_files').mkdir()
        (work/'output_files/AmigaClassic.fit.summary').write_text(
            'Fitter Status : Successful - fixture only\nQuartus Prime Version : '+VERSION+'\nDevice : 5CSEBA6U23I7\n')
        (work/'build_id.v').write_text('`define BUILD_DATE "original-fit-fixture"\n')
        (work/'output_files/AmigaClassic.rbf').write_bytes(b'must not be archived')
        (artifact/'quartus-version.txt').write_text('Quartus Prime Shell\nVersion '+VERSION+'\n')
        (artifact/'python-version.txt').write_text('Python fixture\n')
        archiver.archive_project(work,artifact,'fx68k','timing_gate')
        bindir=base/'bin'; bindir.mkdir()
        stub='''#!/usr/bin/env python3
import os, pathlib, sys
name=pathlib.Path(sys.argv[0]).name
if sys.argv[1:]==['--version']:
    version='17.0.2 Build 602 07/19/2017 SJ Lite Edition'
    if os.environ.get('FAKE_BAD_TOOL')==name: version=version.replace('602','603')
    print(name+' MOCK ONLY\\nVersion '+version)
    sys.exit(0)
with open(os.environ['FAKE_TRACE'],'a') as f: f.write(name+' '+repr(sys.argv[1:])+'\\n')
if name=='quartus_sta':
    if os.environ.get('FAKE_STA_FAIL')=='1': sys.exit(19)
    p=pathlib.Path(sys.argv[-1]); p.mkdir(parents=True)
    (p/'fixture-report.txt').write_text('MOCK STA ONLY\\n')
elif name=='quartus_asm':
    if os.environ.get('FAKE_ASM_FAIL')=='1': sys.exit(23)
    pathlib.Path('output_files/AmigaClassic.rbf').write_bytes(b'MOCK ASSEMBLER OUTPUT; NOT A BITSTREAM')
else: sys.exit('UNEXPECTED compile/flow command')
'''
        for name in ('quartus_sh','quartus_sta','quartus_asm'):
            p=bindir/name; p.write_text(stub); p.chmod(0o755)

    @classmethod
    def tearDownClass(cls): cls.base_tmp.cleanup()

    def setUp(self):
        self.tmp=tempfile.TemporaryDirectory(prefix='classic-recheck-fixture-')
        self.addCleanup(self.tmp.cleanup)
        self.path=Path(self.tmp.name)
        self.root=self.path/'source'; self.artifact=self.path/'artifact'; self.out=self.path/'result'
        shutil.copytree(str(self.base/'source'),str(self.root))
        shutil.copytree(str(self.base/'artifact'),str(self.artifact))
        self.trace=self.path/'trace.txt'
        patch=mock.patch.dict(os.environ, {'PATH':str(self.base/'bin')+os.pathsep+os.environ['PATH'],
                                           'CLASSIC_BUILD_IMAGE_ID':'fixture-image','FAKE_TRACE':str(self.trace)})
        patch.start(); self.addCleanup(patch.stop)
        for key in ('FAKE_BAD_TOOL','FAKE_GATE_REJECT','FAKE_STA_FAIL','FAKE_ASM_FAIL'):
            os.environ.pop(key,None)

    def run_restore(self,cpu='fx68k'):
        return restore.restore(self.root,self.artifact,self.out,cpu)

    def rejected(self,pattern):
        with self.assertRaisesRegex(ValueError,pattern): self.run_restore()
        self.assertFalse(self.out.exists())

    def rewrite_archive(self,change):
        p=self.artifact/'quartus-project.tar.gz'
        with tarfile.open(str(p),'r:gz') as src:
            entries=[(copy.copy(m),src.extractfile(m).read() if m.isfile() else None) for m in src]
        entries=change(entries)
        with tarfile.open(str(p),'w:gz') as dst:
            for m,data in entries:
                if data is not None: m.size=len(data)
                dst.addfile(m,io.BytesIO(data) if data is not None else None)
        digest=hashlib.sha256(p.read_bytes()).hexdigest()
        (self.artifact/'PROJECT_SHA256SUMS').write_text(digest+'  quartus-project.tar.gz\n')

    def test_valid_restore_preserves_fit_and_generated_build_id(self):
        p=self.run_restore()
        self.assertEqual((self.out/'source-manifest.json').read_bytes(),(self.artifact/'source-manifest.json').read_bytes())
        self.assertEqual((self.out/'project/build_id.v').read_text(),'`define BUILD_DATE "original-fit-fixture"\n')
        self.assertFalse((self.out/'project/output_files/AmigaClassic.rbf').exists())
        self.assertFalse((self.out/'project/releases/old.rbf').exists())
        self.assertFalse(p['fit_rerun'])
        self.assertFalse(self.trace.exists())

    def test_new_auditor_commit_is_separate_and_only_analysis_is_replaced(self):
        old=json.loads((self.artifact/'source-manifest.json').read_text())
        for name in restore.ANALYSIS_FILES:
            with (self.root/name).open('a') as f: f.write('\n# NEW AUDITOR FIXTURE\n')
        (self.root/'README.md').write_text('Updated documentation\n')
        subprocess.check_call(['git','-C',str(self.root),'add','.'])
        subprocess.check_call(['git','-C',str(self.root),'-c','user.name=Fixture','-c','user.email=fixture@example.invalid',
                               'commit','-qm','Auditor only'])
        p=self.run_restore()
        self.assertEqual(p['fit']['source_commit'],old['source_commit'])
        self.assertNotEqual(p['fit']['source_commit'],p['auditor']['source_commit'])
        self.assertNotIn('NEW AUDITOR',(self.out/'fit-auditor/timing.tcl').read_text())
        self.assertIn('NEW AUDITOR',(self.out/'project/tools/classic/timing.tcl').read_text())
        self.assertEqual((self.out/'project/README.md').read_text(),'fixture only\n')

    def test_new_collector_absent_in_old_fit_is_allowed(self):
        p=self.artifact/'source-manifest.json'
        m=json.loads(p.read_text()); m['files']=[x for x in m['files'] if x['path']!='tools/classic/platform_clock_inventory.tcl']
        data=(json.dumps(m,indent=2)+'\n').encode(); p.write_bytes(data)
        def change(entries):
            return [(i,data if i.name=='source-manifest.json' else b) for i,b in entries
                    if i.name!='project/tools/classic/platform_clock_inventory.tcl']
        self.rewrite_archive(change)
        self.run_restore()
        self.assertTrue((self.out/'project/tools/classic/platform_clock_inventory.tcl').is_file())

    def test_hdl_qsf_qip_sdc_tcl_microcode_changes_reject(self):
        for name in ('rtl/top.v','AmigaClassic.qsf','classic.qip','sys/sys.sdc','sys/sys.tcl','rtl/ucode.mem','rtl/microcode_without_extension'):
            with self.subTest(path=name):
                p=self.root/name; old=p.read_bytes(); p.write_bytes(old+b'changed\n')
                self.rejected('Synthesis inputs differ')
                p.write_bytes(old)

    def test_new_and_deleted_hdl_reject(self):
        p=self.root/'rtl/new.sv'; p.write_text('module new; endmodule\n')
        self.rejected('Synthesis inputs differ'); p.unlink()
        (self.root/'rtl/top.v').unlink(); self.rejected('Synthesis inputs differ')

    def test_checkout_symlink_rejects(self):
        p=self.root/'rtl/top.v'; p.unlink(); p.symlink_to('/etc/hosts')
        self.rejected('symlink')

    def test_cpu_mismatch_rejects(self):
        with self.assertRaisesRegex(ValueError,'CPU'): self.run_restore('nuked')

    def test_image_identity_required(self):
        os.environ.pop('CLASSIC_BUILD_IMAGE_ID')
        self.rejected('CLASSIC_BUILD_IMAGE_ID')

    def test_each_tool_version_must_match(self):
        for command in ('quartus_sh','quartus_sta','quartus_asm'):
            with self.subTest(command=command):
                os.environ['FAKE_BAD_TOOL']=command
                self.rejected('does not match')

    def test_checksum_rejects_corruption(self):
        with (self.artifact/'quartus-project.tar.gz').open('ab') as f: f.write(b'corrupt')
        self.rejected('SHA-256 mismatch')

    def test_external_manifest_must_match_internal_copy(self):
        p=self.artifact/'source-manifest.json'; m=json.loads(p.read_text()); m['source_commit']='a'*40
        p.write_text(json.dumps(m)); self.rejected('metadata differs')

    def test_archived_source_checksum_checked(self):
        self.rewrite_archive(lambda es:[(m,b+'tampered'.encode() if m.name=='project/rtl/top.v' else b) for m,b in es])
        self.rejected('Archived source checksum')

    def test_qsf_override_is_checked(self):
        self.rewrite_archive(lambda es:[(m,b+b'# tampered\n' if m.name=='project/AmigaClassic.qsf' else b) for m,b in es])
        self.rejected('Staged QSF checksum')

    def quartus_qsf_rewrite(self, extra=lambda data:data):
        def change(entries):
            result=[]
            for info,data in entries:
                if info.name=='project/AmigaClassic.qsf':
                    data=data.replace(b'"17.0.2 Standard Edition"',b'"17.0.2 Lite Edition"')
                    data=data.replace(b'set_global_assignment -name TIMEQUEST_MULTICORNER_ANALYSIS OFF\n',b'')
                    data=extra(data)
                result.append((info,data))
            return result
        self.rewrite_archive(change)

    def test_observed_quartus_qsf_rewrite_preserves_fitted_bytes_and_provenance(self):
        self.quartus_qsf_rewrite()
        with tarfile.open(str(self.artifact/'quartus-project.tar.gz'),'r:gz') as archive:
            fitted=archive.extractfile('project/AmigaClassic.qsf').read()
        result=self.run_restore()
        self.assertEqual((self.out/'project/AmigaClassic.qsf').read_bytes(),fitted)
        proof=result['fit']['qsf_identity']
        self.assertNotEqual(proof['staged_sha256'],proof['fitted_sha256'])
        self.assertEqual(proof['fitted_sha256'],hashlib.sha256(fitted).hexdigest())
        self.assertEqual(proof['transformation'],
                         'quartus_17_0_2_build_602_standard_to_lite_metadata_and_shadowed_multicorner_off_removal')

    def test_qsf_rewrite_does_not_allow_any_additional_assignment_change(self):
        self.quartus_qsf_rewrite(lambda data:data.replace(b'TOP_LEVEL_ENTITY top',b'TOP_LEVEL_ENTITY other'))
        self.rejected('not the documented Quartus rewrite')

    def test_partial_fit_rejected(self):
        self.rewrite_archive(lambda es:[(m,b.replace(b'Successful',b'Failed') if m.name.endswith('.fit.summary') else b) for m,b in es])
        self.rejected('successful fit')

    def test_empty_database_rejected(self):
        self.rewrite_archive(lambda es:[(m,b) for m,b in es if not m.name.startswith('project/db/')])
        self.rejected('no non-empty Quartus database')

    def test_unsafe_members_rejected_before_output_created(self):
        original=(self.artifact/'quartus-project.tar.gz').read_bytes()
        for name,kind,link in (
            ('project/../../escape',tarfile.REGTYPE,''),('/absolute',tarfile.REGTYPE,''),
            ('project/link',tarfile.SYMTYPE,'/etc'),('project/hard',tarfile.LNKTYPE,'project/rtl/top.v'),
            ('project/device',tarfile.CHRTYPE,''),('project/pipe',tarfile.FIFOTYPE,''),
            ('project/output_files/hidden.RBF',tarfile.REGTYPE,''),
            ('project/rtl/top.v',tarfile.REGTYPE,''),('project//alias',tarfile.REGTYPE,'')):
            with self.subTest(member=name):
                (self.artifact/'quartus-project.tar.gz').write_bytes(original)
                m=tarfile.TarInfo(name); m.type=kind; m.linkname=link
                self.rewrite_archive(lambda es:es+[(m,b'bad' if kind==tarfile.REGTYPE else None)])
                self.rejected('Unsafe|Unexpected|forbidden|programming file|Duplicate')

    def test_existing_directory_and_dangling_symlink_are_untouched(self):
        self.out.mkdir(); sentinel=self.out/'sentinel'; sentinel.write_text('keep')
        with self.assertRaisesRegex(ValueError,'already exists'): self.run_restore()
        self.assertEqual(sentinel.read_text(),'keep')
        shutil.rmtree(str(self.out)); self.out.symlink_to(self.path/'absent')
        with self.assertRaisesRegex(ValueError,'already exists'): self.run_restore()
        self.assertTrue(self.out.is_symlink())

    def shell_recheck(self):
        p=subprocess.run(['bash',str(self.root/'tools/classic/recheck.sh'),'fx68k',str(self.artifact),str(self.out)],
                         stdout=subprocess.PIPE,stderr=subprocess.STDOUT)
        (self.path/'shell.log').write_bytes(p.stdout)
        return p

    def test_mock_orchestration_gate_pass_calls_sta_then_asm_only(self):
        p=self.shell_recheck(); self.assertEqual(p.returncode,0,p.stdout.decode())
        calls=self.trace.read_text().splitlines()
        self.assertEqual([x.split()[0] for x in calls],['quartus_sta','quartus_asm'])
        self.assertIn('--read_settings_files=off',calls[1])
        r=json.loads((self.out/'recheck-result.json').read_text())
        self.assertTrue(r['rbf_packaged']); self.assertFalse(r['fit_rerun'])
        self.assertTrue((self.out/'SHA256SUMS').is_file())

    def test_mock_gate_rejection_prevents_asm_and_keeps_reports(self):
        os.environ['FAKE_GATE_REJECT']='1'
        p=self.shell_recheck(); self.assertNotEqual(p.returncode,0)
        self.assertEqual([x.split()[0] for x in self.trace.read_text().splitlines()],['quartus_sta'])
        self.assertFalse((self.out/'AmigaClassic-fx68k.rbf').exists())
        self.assertTrue((self.out/'reports/classic-audit/fixture-report.txt').is_file())
        self.assertFalse(json.loads((self.out/'recheck-result.json').read_text())['rbf_packaged'])

    def test_mock_sta_error_prevents_gate_and_asm(self):
        os.environ['FAKE_STA_FAIL']='1'
        p=self.shell_recheck(); self.assertEqual(p.returncode,19)
        self.assertEqual([x.split()[0] for x in self.trace.read_text().splitlines()],['quartus_sta'])
        self.assertFalse((self.out/'timing-acceptance.json').exists())

    def test_mock_asm_error_prevents_package(self):
        os.environ['FAKE_ASM_FAIL']='1'
        p=self.shell_recheck(); self.assertEqual(p.returncode,23)
        self.assertFalse((self.out/'AmigaClassic-fx68k.rbf').exists())
        self.assertFalse(json.loads((self.out/'recheck-result.json').read_text())['rbf_packaged'])


if __name__=='__main__': unittest.main(verbosity=2)
