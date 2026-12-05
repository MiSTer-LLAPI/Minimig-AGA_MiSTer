#!/usr/bin/env python3
"""Verify simulation-run provenance before restoring a fitted CI checkpoint.

A later test-harness correction may validate the CURRENT source commit while
reusing a fit. restore_project.py independently requires all synthesis inputs
and constraints to match that fit; this helper does not waive that requirement.
"""
import argparse
import json
from pathlib import Path
import re


def require(condition, message):
    if not condition:
        raise ValueError(message)


def verify_run(run, jobs, run_id, repository):
    require(type(run_id) is int and run_id > 0, 'Invalid run ID')
    require(run['id'] == run_id, 'Run ID mismatch')
    require(run['repository']['full_name'] == repository and
            run['head_repository']['full_name'] == repository,
            'Repository mismatch')
    require(run['path'] == '.github/workflows/amiga-classic.yml', 'Wrong workflow')
    require(re.match(r'^[0-9a-f]{40}$', run['head_sha']) is not None, 'Invalid commit')
    require(type(run['run_number']) is int and run['run_number'] > 0,
            'Invalid workflow run number')
    require(jobs['total_count'] == len(jobs['jobs']), 'Incomplete job list')
    require(all(job['head_sha'] == run['head_sha'] for job in jobs['jobs']),
            'Job/run source mismatch')


def validate(fit_run, fit_jobs, fit_id, repository, cpu, current_sha,
             validation_run=None, validation_jobs=None, validation_id=None):
    require(cpu in ('fx68k', 'nuked', 'jtframe'), 'Unknown CPU')
    require(re.match(r'^[0-9a-f]{40}$', current_sha) is not None, 'Invalid current commit')
    verify_run(fit_run, fit_jobs, fit_id, repository)
    supplied = (validation_run is not None, validation_jobs is not None,
                validation_id is not None)
    require(all(supplied) or not any(supplied), 'Incomplete replacement validation')
    if all(supplied):
        verify_run(validation_run, validation_jobs, validation_id, repository)
        require(validation_run['status'] == 'completed', 'Validation run still active')
        require(validation_run['conclusion'] == 'success', 'Validation workflow did not pass')
        require(validation_run['event'] in ('push', 'workflow_dispatch'),
                'Replacement validation must test a direct commit checkout')
        require(validation_run['head_sha'] == current_sha,
                'Replacement validation must test the current commit')
        run, jobs = validation_run, validation_jobs
        mode = 'current_commit_validation'
    else:
        run, jobs = fit_run, fit_jobs
        mode = 'original_fit_validation'
    accepted_jobs = []
    for name in ('functional', 'system ('+cpu+')'):
        matches = [job for job in jobs['jobs'] if job['name'] == name]
        require(len(matches) == 1, 'Missing or duplicate validation job: '+name)
        job = matches[0]
        require(job['status'] == 'completed' and job['conclusion'] == 'success',
                'Simulation not passed: '+name)
        accepted_jobs.append({'id': job['id'], 'name': name,
                              'head_sha': job['head_sha'], 'conclusion': 'success'})
    return {
        'schema': 1, 'cpu': cpu, 'mode': mode, 'repository': repository,
        'fit_run': fit_id, 'fit_source_commit': fit_run['head_sha'],
        'validation_run': run['id'], 'validation_source_commit': run['head_sha'],
        'auditor_source_commit': current_sha, 'validation_jobs': accepted_jobs,
        'synthesis_identity_verified_here': False,
        'synthesis_identity_required_by': 'restore_project.py',
        'timing_acceptance_implied': False,
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ('fit-run', 'fit-jobs', 'fit-id', 'repository', 'cpu', 'head-sha', 'output'):
        parser.add_argument('--'+name, required=True)
    for name in ('validation-run', 'validation-jobs', 'validation-id'):
        parser.add_argument('--'+name)
    args = parser.parse_args()
    read = lambda path: json.loads(Path(path).read_text())
    proof = validate(read(args.fit_run), read(args.fit_jobs), int(args.fit_id),
                     args.repository, args.cpu, args.head_sha,
                     read(args.validation_run) if args.validation_run else None,
                     read(args.validation_jobs) if args.validation_jobs else None,
                     int(args.validation_id) if args.validation_id else None)
    Path(args.output).write_text(json.dumps(proof, indent=2, sort_keys=True)+'\n')
    print(read(args.fit_run)['run_number'])


if __name__ == '__main__':
    main()
