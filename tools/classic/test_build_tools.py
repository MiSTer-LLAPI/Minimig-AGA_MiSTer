#!/usr/bin/env python3
"""Synthetic gate regression; no FPGA synthesis or hardware is simulated."""
import importlib.util
import json
from pathlib import Path
import subprocess
import tempfile
import unittest

spec = importlib.util.spec_from_file_location('classic_timing', Path(__file__).with_name('check_timing.py'))
timing = importlib.util.module_from_spec(spec)
spec.loader.exec_module(timing)


class TimingGate(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.path = Path(self.tmp.name)
        self.files = {
            'complete.tsv': 'schema\t1\nproject\tAmigaClassic\ncpu\tfx68k\ncorners\t2\nconstraint_mode\tstatic_pal_pll\n',
            'corners.tsv': 'id\tname\tmodel\ttemperature_c\tvoltage\ncorner0\tslow100\tslow\t100\t1.1\ncorner1\tfast0\tfast\t0\t1.1\n',
            'slack.tsv': 'corner\tcheck\tpaths\tworst_slack_ns\n'+''.join(
                '%s\t%s\t1\t0.100\n' % (corner, check)
                for corner in ('corner0', 'corner1') for check in timing.CHECKS),
            'clocks.tsv': 'name\tperiod_ns\tpositive_registers\tnegative_registers\tmaster\n'
                          'FPGA_CLK2_50\t20\t2\t0\t\n'
                          'emu|pll|out0\t8.811\t300\t0\tFPGA_CLK2_50\n'
                          'emu|pll|out1\t35.242\t900\t1\tFPGA_CLK2_50\n',
            'clock-checks.rpt': '; Check ; Number of Issues Found ;\n'+''.join(
                '; %s ; 0 ;\n' % check for check in timing.CLOCK_CHECKS),
            'clocks.rpt': 'Synthetic fixture only\n',
            'io-checks.rpt': 'Synthetic fixture only\n',
            'unconstrained-paths.rpt': 'Synthetic fixture only\n',
        }

    def result(self):
        for name, text in self.files.items():
            (self.path/name).write_text(text)
        return timing.audit(self.path)

    def test_complete_static_audit(self):
        result = self.result()
        self.assertTrue(result['accepted'], result)
        self.assertFalse(result['hardware_validated'])
        self.assertFalse(result['runtime_pll_modes_validated'])
        self.assertFalse(result['external_io_timing_validated'])

    def test_every_negative_slack_rejects_even_when_later_corner_passes(self):
        original = self.files['slack.tsv']
        for check in timing.CHECKS:
            with self.subTest(check=check):
                self.files['slack.tsv'] = original.replace('corner0\t%s\t1\t0.100' % check,
                                                          'corner0\t%s\t1\t-0.001' % check)
                result = self.result()
                self.assertFalse(result['accepted'])
                self.assertEqual(result['worst_slack_ns'][check], -0.001)

    def test_missing_and_nonfinite_path_data(self):
        original = self.files['slack.tsv']
        for change in (original.replace('corner0\tsetup\t1\t0.100\n', ''),
                       original.replace('corner0\tsetup\t1\t0.100', 'corner0\tsetup\t0\t'),
                       original.replace('0.100', 'nan'), original.replace('0.100', 'inf')):
            self.files['slack.tsv'] = change
            self.assertFalse(self.result()['accepted'])

    def test_missing_completion_or_corner_rejects(self):
        self.files['complete.tsv'] = ''
        self.assertFalse(self.result()['accepted'])
        self.files['complete.tsv'] = 'schema\t1\nproject\tAmigaClassic\ncpu\tfx68k\ncorners\t1\nconstraint_mode\tstatic_pal_pll\n'
        self.assertFalse(self.result()['accepted'])

    def test_missing_wrong_unused_or_unrelated_core_clock_rejects(self):
        original = self.files['clocks.tsv']
        for change in (original.replace('FPGA_CLK2_50', 'FPGA_CLK3_50'),
                       original.replace('8.811', '10.000'), original.replace('35.242', '40.000'),
                       original.replace('\t300\t0\t', '\t0\t0\t'),
                       original.replace('emu|pll|out0', 'pll_hdmi|out0')):
            self.files['clocks.tsv'] = change
            self.assertFalse(self.result()['accepted'])

    def test_all_clock_issues_and_truncated_checks_reject(self):
        original = self.files['clock-checks.rpt']
        for check in timing.CLOCK_CHECKS:
            self.files['clock-checks.rpt'] = original.replace('; %s ; 0 ;' % check, '; %s ; 1 ;' % check)
            self.assertFalse(self.result()['accepted'])
        self.files['clock-checks.rpt'] = original.replace('; no_clock ; 0 ;\n', '')
        self.assertFalse(self.result()['accepted'])

    def test_report_duplicate_does_not_hide_earlier_violation(self):
        self.files['clock-checks.rpt'] = '; no_clock ; 4 ;\n'+self.files['clock-checks.rpt']
        self.assertFalse(self.result()['accepted'])

    def test_unknown_cpu_and_format_fail_closed(self):
        self.files['complete.tsv'] = self.files['complete.tsv'].replace('fx68k', 'jotego')
        self.assertFalse(self.result()['accepted'])

    def test_cli_writes_rejection_and_exits_nonzero(self):
        self.result()
        (self.path/'slack.tsv').unlink()
        result_file = self.path/'result.json'
        proc = subprocess.run(['python3', str(Path(__file__).with_name('check_timing.py')),
                               str(self.path), str(result_file)], capture_output=True)
        self.assertEqual(proc.returncode, 1)
        self.assertFalse(json.loads(result_file.read_text())['accepted'])


if __name__ == '__main__':
    unittest.main(verbosity=2)
