"""Tests for Ado-TestRunTool.sh / Ado-TestRunTool.ps1 against a mock endpoint.

Each test starts (once per class) the loopback mock from mock_ado_server.py,
runs the tool with AZURE_DEVOPS_BASE_URI pointed at it, and then verifies the
requests the mock recorded: method, path, query (api-version=7.1, paging),
Authorization header, and request bodies.

Run from the repository root:
    python3 -m unittest discover -s tests -v

Bash tests always run (need bash + curl + jq). The PowerShell tests run when
pwsh is installed and are skipped otherwise.
"""

import base64
import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

TESTS_DIR = Path(__file__).resolve().parent
REPO = TESTS_DIR.parent
sys.path.insert(0, str(TESTS_DIR))

from mock_ado_server import make_server

ORG = 'mockorg'
PROJ = 'mockproj'
BIG_PROJ = 'bigproj'
PAT = 'test-pat'
AUTH_HEADER = 'Basic ' + base64.b64encode((':' + PAT).encode('ascii')).decode('ascii')

RUNS_PATH = f'/{ORG}/{PROJ}/_apis/test/runs'
BIG_RUNS_PATH = f'/{ORG}/{BIG_PROJ}/_apis/test/runs'
IDENTITIES_PATH = f'/{ORG}/_apis/identities'
PLANS_PATH = f'/{ORG}/{PROJ}/_apis/testplan/plans'
SUITE_PATH = f'{PLANS_PATH}/20/suites/87'

CSV_HEADER = ('"id","name","state","outcome","planId","isAutomated","startedDate",'
              '"completedDate","createdDate","totalTests","passedTests","failedTests","webAccessUrl",'
              '"startedBy","startedByUniqueName","owner","ownerUniqueName"')


class ToolTestBase:
    script = None
    flags = {}

    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.TemporaryDirectory()
        cls.log_path = Path(cls.tmp.name) / 'requests.jsonl'
        cls.log_path.touch()
        cls.server, cls.state, _ = make_server(str(cls.log_path))
        host, port = cls.server.server_address[:2]
        cls.base_uri = f'http://{host}:{port}'

    @classmethod
    def tearDownClass(cls):
        cls.server.shutdown()
        cls.server.server_close()
        cls.tmp.cleanup()

    def setUp(self):
        self.state.reset()
        self.log_path.write_text('')

    def run_tool(self, opts=None, project=PROJ, pat=True, cwd=None):
        opts = opts or {}
        if self.script == 'bash':
            cmd = ['bash', str(REPO / 'Ado-TestRunTool.sh'), '-o', ORG, '-p', project]
        else:
            cmd = ['pwsh', '-NoProfile', '-NonInteractive', '-File',
                   str(REPO / 'Ado-TestRunTool.ps1'), '-Organization', ORG, '-Project', project]
        for key, value in opts.items():
            flag = self.flags[key]
            if value is True:
                cmd.append(flag)
            else:
                cmd += [flag, str(value)]
        env = dict(os.environ)
        env.pop('AZDO_PAT', None)
        env['AZURE_DEVOPS_BASE_URI'] = self.base_uri
        env['NO_COLOR'] = '1'
        if pat:
            env['AZURE_DEVOPS_PAT'] = PAT
        else:
            env.pop('AZURE_DEVOPS_PAT', None)
        return subprocess.run(cmd, capture_output=True, text=True, env=env, cwd=cwd, timeout=120)

    def reqs(self):
        return [json.loads(line) for line in self.log_path.read_text().splitlines() if line.strip()]

    def assert_requests_wellformed(self, reqs):
        for r in reqs:
            self.assertEqual(r['query'].get('api-version'), ['7.1'],
                             f"api-version missing/wrong on {r['method']} {r['path']} query={r['query']}")
            self.assertEqual(r['headers'].get('authorization'), AUTH_HEADER,
                             f"wrong Authorization header on {r['method']} {r['path']}")

    @staticmethod
    def seq(reqs):
        return [(r['method'], r['path']) for r in reqs]

    def test_list_runs_single_page(self):
        with tempfile.TemporaryDirectory() as d:
            out_csv = Path(d) / 'runs.csv'
            res = self.run_tool({'list': True, 'out': out_csv})
            self.assertEqual(res.returncode, 0, res.stderr)
            reqs = self.reqs()
            self.assert_requests_wellformed(reqs)
            self.assertEqual(self.seq(reqs), [('GET', RUNS_PATH), ('GET', IDENTITIES_PATH)])
            self.assertEqual(reqs[0]['query'].get('$top'), ['1000'])
            self.assertEqual(reqs[0]['query'].get('$skip'), ['0'])
            self.assertEqual(reqs[0]['query'].get('includeRunDetails'), ['true'])
            self.assertEqual(reqs[1]['query'].get('id'), ['mock-user-id'])
            lines = out_csv.read_text(encoding='utf-8-sig').splitlines()
            self.assertEqual(lines[0], CSV_HEADER)
            self.assertEqual(len(lines), 3)
            self.assertIn('Nightly regression', '\n'.join(lines))
            self.assertIn('Jane Doe', '\n'.join(lines))
            self.assertIn('jane.doe@example.com', '\n'.join(lines))

    def test_list_runs_paging(self):
        with tempfile.TemporaryDirectory() as d:
            out_csv = Path(d) / 'runs.csv'
            res = self.run_tool({'list': True, 'out': out_csv}, project=BIG_PROJ)
            self.assertEqual(res.returncode, 0, res.stderr)
            reqs = self.reqs()
            self.assert_requests_wellformed(reqs)
            self.assertEqual(self.seq(reqs), [('GET', BIG_RUNS_PATH), ('GET', BIG_RUNS_PATH), ('GET', IDENTITIES_PATH)])
            runs_reqs = [r for r in reqs if r['path'] == BIG_RUNS_PATH]
            self.assertEqual([r['query'].get('$skip') for r in runs_reqs], [['0'], ['1000']])
            self.assertTrue(all(r['query'].get('$top') == ['1000'] for r in runs_reqs))
            lines = out_csv.read_text(encoding='utf-8-sig').splitlines()
            self.assertEqual(lines[0], CSV_HEADER)
            self.assertEqual(len(lines), 1 + 1003)

    def test_list_runs_default_output_file(self):
        with tempfile.TemporaryDirectory() as d:
            res = self.run_tool({'list': True}, cwd=d)
            self.assertEqual(res.returncode, 0, res.stderr)
            files = list(Path(d).glob('testruns-*.csv'))
            self.assertEqual(len(files), 1, f'expected one timestamped CSV in {d}')
            self.assertEqual(len(files[0].read_text(encoding='utf-8-sig').splitlines()), 3)

    def test_delete_run(self):
        res = self.run_tool({'run': 1234, 'force': True})
        self.assertEqual(res.returncode, 0, res.stderr)
        reqs = self.reqs()
        self.assert_requests_wellformed(reqs)
        self.assertEqual(self.seq(reqs), [
            ('GET', f'{RUNS_PATH}/1234'),
            ('GET', f'{RUNS_PATH}/1234/results'),
            ('DELETE', f'{RUNS_PATH}/1234'),
            ('GET', f'{RUNS_PATH}/1234'),
            ('GET', f'{RUNS_PATH}/1234/results'),
        ])
        self.assertEqual(reqs[1]['query'].get('$top'), ['1000'])
        self.assertEqual(reqs[1]['query'].get('$skip'), ['0'])
        self.assertIn('Verified: run #1234 no longer exists (404).', res.stdout)
        self.assertIn('Verified: no resolvable results remain (404).', res.stdout)

    def test_delete_run_not_found(self):
        res = self.run_tool({'run': 9999, 'force': True})
        self.assertNotEqual(res.returncode, 0)
        self.assertIn('not found (404)', res.stderr)
        reqs = self.reqs()
        self.assert_requests_wellformed(reqs)
        self.assertEqual(self.seq(reqs), [('GET', f'{RUNS_PATH}/9999')])
        self.assertNotIn('DELETE', [r['method'] for r in reqs])

    def test_delete_run_whatif_sends_no_delete(self):
        res = self.run_tool({'run': 1234, 'whatif': True})
        self.assertEqual(res.returncode, 0, res.stderr)
        self.assertIn('WhatIf', res.stdout)
        reqs = self.reqs()
        self.assert_requests_wellformed(reqs)
        self.assertEqual([r['method'] for r in reqs], ['GET', 'GET'])
        self.assertNotIn('DELETE', [r['method'] for r in reqs])

    def test_update_suite_parent_autodetect_plan(self):
        res = self.run_tool({'suite': 87, 'parent': 81, 'force': True})
        self.assertEqual(res.returncode, 0, res.stderr)
        reqs = self.reqs()
        self.assert_requests_wellformed(reqs)
        self.assertEqual(self.seq(reqs), [
            ('GET', PLANS_PATH),
            ('GET', f'{PLANS_PATH}/10/suites/87'),
            ('GET', SUITE_PATH),
            ('PATCH', SUITE_PATH),
        ])
        patch = reqs[-1]
        self.assertTrue(patch['headers'].get('content-type', '').startswith('application/json'))
        self.assertEqual(json.loads(patch['body']), {'name': None, 'parentSuite': {'id': 81}})
        self.assertIn('Parent updated.', res.stdout)
        self.assertIn('now has parent #81', res.stdout)

    def test_update_suite_parent_with_plan_id(self):
        res = self.run_tool({'suite': 87, 'parent': 81, 'plan': 20, 'force': True})
        self.assertEqual(res.returncode, 0, res.stderr)
        reqs = self.reqs()
        self.assert_requests_wellformed(reqs)
        self.assertEqual(self.seq(reqs), [('GET', SUITE_PATH), ('PATCH', SUITE_PATH)])
        self.assertEqual(json.loads(reqs[-1]['body']), {'name': None, 'parentSuite': {'id': 81}})

    def test_update_suite_parent_rejects_self_parent(self):
        res = self.run_tool({'suite': 87, 'parent': 87, 'force': True})
        self.assertNotEqual(res.returncode, 0)
        self.assertIn('cannot be its own parent', res.stderr)
        self.assertNotIn('PATCH', [r['method'] for r in self.reqs()])

    def test_missing_pat_aborts_before_any_request(self):
        res = self.run_tool({'list': True}, pat=False)
        self.assertNotEqual(res.returncode, 0)
        self.assertIn('AZURE_DEVOPS_PAT', res.stderr)
        self.assertEqual(self.reqs(), [])


class BashToolTest(ToolTestBase, unittest.TestCase):
    script = 'bash'
    flags = {
        'run': '-r', 'list': '-l', 'suite': '-s', 'parent': '-n', 'plan': '-P',
        'out': '-O', 'force': '-f', 'whatif': '-w',
    }


@unittest.skipUnless(shutil.which('pwsh'), 'pwsh (PowerShell) is not installed')
class Ps1ToolTest(ToolTestBase, unittest.TestCase):
    script = 'ps1'
    flags = {
        'run': '-RunId', 'list': '-ListRuns', 'suite': '-SuiteId', 'parent': '-NewParentId',
        'plan': '-PlanId', 'out': '-OutputPath', 'force': '-Force', 'whatif': '-WhatIf',
    }


if __name__ == '__main__':
    unittest.main()
