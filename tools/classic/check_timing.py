#!/usr/bin/env python3
"""Reject missing clocks, incomplete audits and any negative corner slack."""
import csv
import json
import math
from pathlib import Path
import re
import sys

CHECKS = ('setup', 'hold', 'recovery', 'removal', 'minimum_pulse_width')
CLOCK_CHECKS = ('no_clock', 'multiple_clock', 'generated_clock', 'loops',
                'pll_cross_check', 'uncertainty')


def rows(path):
    with path.open(newline='') as stream:
        return list(csv.DictReader(stream, delimiter='\t'))


def number(value):
    result = float(value)
    if not math.isfinite(result):
        raise ValueError('Non-finite timing value: '+value)
    return result


def clock_check_counts(text):
    found = {name: [] for name in CLOCK_CHECKS}
    for line in text.splitlines():
        fields = re.split(r'\s*[;|]\s*|\s+', line.strip(' ;|\t\r\n'))
        if len(fields) >= 2 and fields[0] in found and fields[1].isdigit():
            found[fields[0]].append(int(fields[1]))
    if any(not values for values in found.values()):
        raise ValueError('Incomplete/unrecognised check_timing summary; every clock check is required')
    # Do not let a later zero hide a previously reported violation.
    return {name: max(values) for name, values in found.items()}


def audit(directory):
    directory = Path(directory)
    failures = []
    result = {'accepted': False, 'scope': 'fitted static PAL PLL, all available device corners',
              'hardware_validated': False, 'runtime_pll_modes_validated': False,
              'external_io_timing_validated': False, 'failures': failures}
    try:
        with (directory/'complete.tsv').open(newline='') as stream:
            metadata = dict(csv.reader(stream, delimiter='\t'))
        if metadata.get('schema') != '1' or metadata.get('project') != 'AmigaClassic':
            raise ValueError('Missing/wrong audit schema or project')
        if metadata.get('cpu') not in ('fx68k', 'nuked', 'jtframe'):
            raise ValueError('Unsupported or missing CPU audit target')
        if metadata.get('constraint_mode') != 'static_pal_pll':
            raise ValueError('Unknown constraint mode')
        result['cpu'] = metadata['cpu']
        corner_rows = rows(directory/'corners.tsv')
        corners = {row['id']: row for row in corner_rows}
        if len(corners) != len(corner_rows) or len(corners) != int(metadata['corners']):
            raise ValueError('Truncated or duplicate operating-condition records')
        if len(corners) < 2 or not {'fast', 'slow'}.issubset({row['model'].lower() for row in corner_rows}):
            raise ValueError('Both fast and slow operating-condition models are required')
        result['operating_conditions'] = corner_rows
        seen = set()
        worst = {}
        for row in rows(directory/'slack.tsv'):
            corner, check = row['corner'], row['check']
            key = corner, check
            if corner not in corners or check not in CHECKS or key in seen:
                raise ValueError('Unknown/duplicate timing check: '+str(key))
            seen.add(key)
            if int(row['paths']) <= 0:
                raise ValueError('No analysed path for '+str(key))
            slack = number(row['worst_slack_ns'])
            worst[check] = min(worst.get(check, slack), slack)
            if slack < 0:
                failures.append('%s %s slack is %s ns' % (corner, check, slack))
        if seen != {(corner, check) for corner in corners for check in CHECKS}:
            raise ValueError('Audit lacks one or more timing checks/corners')
        result['worst_slack_ns'] = worst

        clocks = rows(directory/'clocks.tsv')
        names = set()
        core = []
        root_clock = False
        for clk in clocks:
            name, period = clk['name'], number(clk['period_ns'])
            if not name or name in names or period <= 0:
                raise ValueError('Duplicate/invalid clock: '+name)
            names.add(name)
            registers = int(clk['positive_registers']) + int(clk['negative_registers'])
            if registers < 0:
                raise ValueError('Invalid clock fanout: '+name)
            if name == 'FPGA_CLK2_50' and math.isclose(period, 20.0, rel_tol=0.0001):
                root_clock = True
            if 'emu' in name.lower() and 'pll' in name.lower():
                core.append((clk, period, registers))
        if not root_clock:
            failures.append('Missing/incorrect 50 MHz FPGA_CLK2_50 reference clock')
        selected = {}
        for domain, mhz in (('fast', 113.500640), ('system', 28.375160)):
            matches = [(clk, period) for clk, period, registers in core
                       if registers > 0 and clk['master'] and
                       math.isclose(1000.0/period, mhz, rel_tol=0.001)]
            if len(matches) != 1:
                failures.append('Expected one active derived emu PLL %s clock at %.6f MHz, found %d' %
                                (domain, mhz, len(matches)))
            else:
                selected[domain] = {'name': matches[0][0]['name'], 'period_ns': matches[0][1]}
        if len(selected) == 2 and not math.isclose(selected['system']['period_ns']/selected['fast']['period_ns'],
                                                  4.0, rel_tol=0.001):
            failures.append('Core PLL system/fast period ratio is not 4:1')
        result['required_clocks'] = selected
        result['clocks'] = clocks
        counts = clock_check_counts((directory/'clock-checks.rpt').read_text(errors='replace'))
        result['clock_check_issues'] = counts
        failures.extend('check_timing %s: %d issue(s)' % (name, count)
                        for name, count in counts.items() if count)
        # These are retained for review; a passing register timing gate does
        # not establish SDRAM/USER/video connector external timing closure.
        for filename in ('clocks.rpt', 'io-checks.rpt', 'unconstrained-paths.rpt'):
            if not (directory/filename).is_file() or (directory/filename).stat().st_size == 0:
                raise ValueError('Missing coverage report: '+filename)
    except (OSError, ValueError, KeyError, TypeError, csv.Error) as error:
        failures.append(str(error))
    result['accepted'] = not failures
    return result


def main():
    if len(sys.argv) != 3:
        raise SystemExit('Usage: check_timing.py audit-directory result.json')
    result = audit(sys.argv[1])
    rendered = json.dumps(result, indent=2)+'\n'
    Path(sys.argv[2]).write_text(rendered)
    print(rendered, end='')
    return 0 if result['accepted'] else 1


if __name__ == '__main__':
    sys.exit(main())
