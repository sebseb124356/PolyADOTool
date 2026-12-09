"""Loopback-only mock of the Azure DevOps REST API used by the tests.

The server binds to 127.0.0.1 on a random port and never accepts external
connections. Every request is appended as one JSON line to a log file:

    {"method": "GET", "path": "/org/proj/_apis/test/runs",
     "query": {"api-version": ["7.1"], "$top": ["1000"]},
     "headers": {"authorization": "Basic ...", ...}, "body": "..."}

Emulated behavior (api-version 7.1):
  - GET    /{org}/{proj}/_apis/test/runs                      paged list; project
           "bigproj" returns 1000 + 3 runs so tests exercise paging
  - GET    /{org}/{proj}/_apis/test/runs/1234                 run 1234 (404 after delete)
  - DELETE /{org}/{proj}/_apis/test/runs/1234                 204, marks run deleted
  - GET    /{org}/{proj}/_apis/test/runs/1234/results         3 results (404 after delete)
  - GET    /{org}/{proj}/_apis/testplan/plans                 plans 10 and 20
  - GET    /{org}/{proj}/_apis/testplan/plans/20/suites/87    suite 87 (404 in plan 10)
  - PATCH  /{org}/{proj}/_apis/testplan/plans/20/suites/87    applies {"parentSuite": ...}

Standalone use:  python3 tests/mock_ado_server.py [logfile]
"""

import json
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlsplit

RUN_ID = 1234
SUITE_PLAN_ID = 20
SUITE_ID = 87
BIG_PROJECT = 'bigproj'
BIG_RUN_COUNT = 1003


def run_json(run_id):
    return {
        'id': run_id,
        'name': 'Nightly regression' if run_id == RUN_ID else f'Run {run_id}',
        'state': 'Completed',
        'outcome': 'Failed' if run_id == RUN_ID else 'Passed',
        'planId': SUITE_PLAN_ID,
        'isAutomated': True,
        'startedDate': '2024-05-01T10:00:00Z',
        'completedDate': '2024-05-01T10:30:00Z',
        'createdDate': '2024-05-01T09:59:00Z',
        'totalTests': 3,
        'passedTests': 2 if run_id == RUN_ID else 3,
        'failedTests': 1 if run_id == RUN_ID else 0,
        'webAccessUrl': f'https://dev.azure.com/mockorg/mockproj/_testManagement?runId={run_id}',
        # The real runs-list endpoint returns a shallow identity (no uniqueName)
        'startedBy': {
            'id': 'mock-user-id',
            'displayName': 'Jane Doe',
        },
    }


def result_json(result_id, outcome):
    return {'id': result_id, 'outcome': outcome, 'runId': RUN_ID, 'testCaseTitle': f'Test {result_id}'}


class MockState:
    def __init__(self):
        self.reset()

    def reset(self):
        self.deleted_runs = set()
        self.suite_parent = {'id': 5, 'name': 'Root suite'}

    def suite_json(self):
        return {
            'id': SUITE_ID,
            'name': 'Regression suite',
            'plan': {'id': SUITE_PLAN_ID, 'name': 'Plan B'},
            'parentSuite': self.suite_parent,
        }


def make_handler(state, log_path):
    class Handler(BaseHTTPRequestHandler):
        def log_message(self, *args):
            pass

        def _send(self, code, obj=None):
            body = b'' if obj is None else json.dumps(obj).encode('utf-8')
            self.send_response(code)
            if obj is not None:
                self.send_header('Content-Type', 'application/json')
            self.send_header('Content-Length', str(len(body)))
            self.end_headers()
            if body:
                self.wfile.write(body)

        def _record(self, method, body):
            u = urlsplit(self.path)
            entry = {
                'method': method,
                'path': u.path,
                'query': parse_qs(u.query),
                'headers': {k.lower(): v for k, v in self.headers.items()},
                'body': body.decode('utf-8', 'replace'),
            }
            with open(log_path, 'a', encoding='utf-8') as f:
                f.write(json.dumps(entry) + '\n')

        def _read_body(self):
            length = int(self.headers.get('Content-Length') or 0)
            return self.rfile.read(length) if length else b''

        def _route(self, method):
            body = self._read_body()
            self._record(method, body)
            u = urlsplit(self.path)
            parts = [p for p in u.path.split('/') if p]
            q = parse_qs(u.query)
            lowered = [p.lower() for p in parts]
            if '_apis' not in lowered:
                return self._send(404, {'message': f'mock: unrouted {method} {u.path}'})
            api_idx = lowered.index('_apis')
            area, rest = parts[api_idx + 1].lower(), parts[api_idx + 2:]

            if area == 'identities' and method == 'GET':
                value = []
                for i in q.get('id', []):
                    if i == 'mock-user-id':
                        value.append({'id': i, 'displayName': 'Jane Doe',
                                      'uniqueName': 'jane.doe@example.com'})
                return self._send(200, {'count': len(value), 'value': value})

            if area == 'test':
                if rest == ['runs'] and method == 'GET':
                    skip = int(q.get('$skip', ['0'])[0])
                    top = int(q.get('$top', ['1000'])[0])
                    if parts[1] == BIG_PROJECT:
                        ids = list(range(1, BIG_RUN_COUNT + 1))
                        page = ids[skip:skip + top]
                    else:
                        page = [RUN_ID, 1235]
                    return self._send(200, {'count': len(page), 'value': [run_json(i) for i in page]})
                if len(rest) == 2 and rest[0].lower() == 'runs':
                    rid = rest[1]
                    if method == 'GET':
                        if rid == str(RUN_ID) and rid not in state.deleted_runs:
                            return self._send(200, run_json(RUN_ID))
                        return self._send(404, {'message': f'Test run {rid} not found.'})
                    if method == 'DELETE':
                        if rid == str(RUN_ID) and rid not in state.deleted_runs:
                            state.deleted_runs.add(rid)
                            return self._send(204)
                        return self._send(404, {'message': f'Test run {rid} not found.'})
                if len(rest) == 3 and rest[0].lower() == 'runs' and rest[2].lower() == 'results' and method == 'GET':
                    rid = rest[1]
                    if rid == str(RUN_ID) and rid not in state.deleted_runs:
                        results = [result_json(1, 'Passed'), result_json(2, 'Passed'), result_json(3, 'Failed')]
                        return self._send(200, {'count': len(results), 'value': results})
                    return self._send(404, {'message': f'Results for run {rid} not found.'})

            if area == 'testplan':
                if rest == ['plans'] and method == 'GET':
                    return self._send(200, {'count': 2, 'value': [
                        {'id': 10, 'name': 'Plan A'},
                        {'id': 20, 'name': 'Plan B'},
                    ]})
                if len(rest) == 4 and rest[0].lower() == 'plans' and rest[2].lower() == 'suites':
                    pid, sid = rest[1], rest[3]
                    if pid == str(SUITE_PLAN_ID) and sid == str(SUITE_ID):
                        if method == 'GET':
                            return self._send(200, state.suite_json())
                        if method == 'PATCH':
                            payload = json.loads(body.decode('utf-8') or '{}')
                            state.suite_parent = payload.get('parentSuite')
                            return self._send(200, state.suite_json())
                    return self._send(404, {'message': f'Suite {sid} not found in plan {pid}.'})

            return self._send(404, {'message': f'mock: unrouted {method} {u.path}'})

        def do_GET(self):
            self._route('GET')

        def do_DELETE(self):
            self._route('DELETE')

        def do_PATCH(self):
            self._route('PATCH')

        def do_POST(self):
            self._route('POST')

        def do_PUT(self):
            self._route('PUT')

    return Handler


def make_server(log_path, host='127.0.0.1', port=0):
    state = MockState()
    server = ThreadingHTTPServer((host, port), make_handler(state, log_path))
    server.daemon_threads = True
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    return server, state, thread


if __name__ == '__main__':
    import sys

    log = sys.argv[1] if len(sys.argv) > 1 else '/tmp/mock_ado_requests.jsonl'
    server, _, _ = make_server(log)
    host, port = server.server_address[:2]
    print(f'mock Azure DevOps API on http://{host}:{port} (log: {log})')
    try:
        while True:
            time.sleep(3600)
    except KeyboardInterrupt:
        server.shutdown()
