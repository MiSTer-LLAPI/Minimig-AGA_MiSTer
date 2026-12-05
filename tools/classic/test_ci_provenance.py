#!/usr/bin/env python3
"""Run-identity gates, using synthetic GitHub responses rather than network."""
import copy
import unittest
from ci_provenance import validate

REPO = 'MiSTer-LLAPI/Minimig-AGA_MiSTer'
OLD, NEW = 'a'*40, 'b'*40


def fixture(run_id, sha):
    run = {'id': run_id, 'repository': {'full_name': REPO},
           'head_repository': {'full_name': REPO},
           'path': '.github/workflows/amiga-classic.yml', 'head_sha': sha,
           'run_number': run_id, 'status': 'completed', 'conclusion': 'success',
           'event': 'workflow_dispatch'}
    jobs = {'total_count': 2, 'jobs': [
        {'id': run_id*10+i, 'name': name, 'status': 'completed',
         'head_sha': sha, 'conclusion': 'success'}
        for i, name in enumerate(('functional', 'system (fx68k)'))]}
    return run, jobs


class ProvenanceTests(unittest.TestCase):
    def setUp(self):
        self.fit, self.fit_jobs = fixture(10, OLD)
        self.current, self.current_jobs = fixture(20, NEW)

    def check(self, replacement=True):
        extra = (self.current, self.current_jobs, 20) if replacement else ()
        return validate(self.fit, self.fit_jobs, 10, REPO, 'fx68k', NEW, *extra)

    def test_original_success_preserves_fit_source(self):
        # A failed Quartus job can coexist with valid original simulations.
        self.fit['conclusion'] = 'failure'
        proof = self.check(False)
        self.assertEqual(proof['validation_source_commit'], OLD)
        self.assertFalse(proof['synthesis_identity_verified_here'])

    def test_failed_original_needs_passed_current_validation(self):
        self.fit_jobs['jobs'][1]['conclusion'] = 'failure'
        with self.assertRaises(ValueError):
            self.check(False)
        proof = self.check()
        self.assertEqual(proof['fit_source_commit'], OLD)
        self.assertEqual(proof['validation_source_commit'], NEW)
        self.assertEqual(proof['validation_run'], 20)
        self.current['event'] = 'push'
        self.assertEqual(self.check()['validation_run'], 20)

    def test_wrong_run_repository_workflow_or_commit_rejected(self):
        for field, value in (('id', 21), ('repository', {'full_name': 'elsewhere/repo'}),
                             ('head_repository', {'full_name': 'fork/repo'}),
                             ('path', 'another.yml'), ('head_sha', OLD),
                             ('status', 'in_progress'), ('conclusion', 'failure'),
                             ('conclusion', 'cancelled'), ('run_number', 0),
                             ('event', 'pull_request'), ('event', 'pull_request_target')):
            with self.subTest(field=field):
                original = copy.deepcopy(self.current)
                self.current[field] = value
                with self.assertRaises(ValueError): self.check()
                self.current = original

    def test_missing_duplicate_incomplete_or_failed_jobs_rejected(self):
        cases = []
        j = copy.deepcopy(self.current_jobs); j['jobs'].pop(); j['total_count'] = 1; cases.append(j)
        j = copy.deepcopy(self.current_jobs); j['jobs'].append(j['jobs'][0]); j['total_count'] = 3; cases.append(j)
        j = copy.deepcopy(self.current_jobs); j['total_count'] = 3; cases.append(j)
        for field, value in (('conclusion', 'failure'), ('conclusion', 'skipped'),
                             ('status', 'in_progress'), ('head_sha', OLD),
                             ('name', 'system (nuked)')):
            j = copy.deepcopy(self.current_jobs); j['jobs'][1][field] = value; cases.append(j)
        for index, jobs in enumerate(cases):
            with self.subTest(index=index):
                self.current_jobs = jobs
                with self.assertRaises(ValueError): self.check()

    def test_partial_replacement_rejected(self):
        with self.assertRaises(ValueError):
            validate(self.fit, self.fit_jobs, 10, REPO, 'fx68k', NEW, self.current)

    def test_wrong_fit_identity_rejected_even_with_current_pass(self):
        self.fit['id'] = 11
        with self.assertRaises(ValueError): self.check()


if __name__ == '__main__':
    unittest.main()
