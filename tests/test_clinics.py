"""HTTP contract tests using the fake Supabase provider; SQL access is tested separately."""
import json
import threading
import urllib.error
import urllib.request
from http.server import ThreadingHTTPServer
from test_auth import FakeSupabase, KEY, api

CLINIC_ID = 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee'
ROW = {'id': CLINIC_ID, 'name': 'Vet QA', 'address': 'Calle QA 10', 'phone': '123', 'email': None,
       'depositAmount': 0, 'reviewMinutes': 30, 'paymentMinutes': 60, 'isActive': True, 'operatorId': None}

class ClinicProvider(FakeSupabase):
    calls = []
    def do_POST(self):
        token = self.headers.get('Authorization', '').removeprefix('Bearer ')
        assert self.path == '/rest/v1/rpc/m02_clinics'
        assert self.headers.get('apikey') == KEY
        body = json.loads(self.rfile.read(int(self.headers['Content-Length'])))
        self.calls.append((token, body))
        action = body['p_action']
        status, result = 200, ROW
        if action == 'list': result = [ROW] if token == 'superadmin' else []
        elif action == 'get' and token == 'admin': result = None
        elif action == 'archive' and body['p_id'] == CLINIC_ID: status, result = 409, {'code': 'PT409'}
        elif action == 'archive': result = {'id': body['p_id']}
        elif action == 'update' and body['p_id'] != CLINIC_ID: result = None
        data = json.dumps(result).encode()
        self.send_response(status)
        self.send_header('Content-Type', 'application/json')
        self.send_header('Content-Length', str(len(data)))
        self.end_headers()
        self.wfile.write(data)

def request(base, path='', method='GET', token=None, body=None):
    headers = {'X-Role': 'superadmin'}
    if token: headers['Authorization'] = 'Bearer ' + token
    if body is not None: headers['Content-Type'] = 'application/json'
    req = urllib.request.Request(base + '/api/clinics' + path, method=method, headers=headers,
                                 data=json.dumps(body).encode() if body is not None else None)
    try:
        with urllib.request.urlopen(req, timeout=5) as res:
            data = res.read()
            return res.status, json.loads(data) if data else None, res.headers
    except urllib.error.HTTPError as e:
        return e.code, None, e.headers

def main():
    server = ThreadingHTTPServer(('127.0.0.1', 0), ClinicProvider)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    valid = {'name': 'Vet QA', 'address': 'Calle QA 10', 'phone': '123', 'depositAmount': 0}
    path = '/' + CLINIC_ID
    other = '/00000000-0000-0000-0000-000000000001'
    try:
        with api(f'http://127.0.0.1:{server.server_address[1]}', KEY) as base:
            assert request(base)[0] == 401
            assert request(base, token='client')[0] == 403
            assert request(base, method='POST', token='admin', body=valid)[0] == 403
            assert request(base, path, 'PUT', 'client', valid)[0] == 403
            assert request(base, path, 'DELETE', 'admin')[0] == 403
            assert not ClinicProvider.calls
            assert request(base, token='superadmin')[:2] == (200, [ROW])
            assert request(base, token='admin')[:2] == (200, [])
            assert request(base, path, token='admin')[0] == 404
            assert request(base, path, token='superadmin')[:2] == (200, ROW)
            for invalid in ({'name': '', 'address': 'x', 'phone': '1'}, {'name': 'x', 'address': 'y'},
                            {**valid, 'depositAmount': -1}, {**valid, 'paymentMinutes': 0}):
                before = len(ClinicProvider.calls)
                assert request(base, method='POST', token='superadmin', body=invalid)[0] == 400
                assert len(ClinicProvider.calls) == before
            status, row, headers = request(base, method='POST', token='superadmin', body={**valid, 'operatorId': 'forged'})
            assert status == 201 and row == ROW and headers['Location'].endswith(path)
            assert headers['Cache-Control'] == 'no-store'
            token, args = ClinicProvider.calls[-1]
            assert token == 'superadmin' and args['p_action'] == 'create' and args['p_name'] == 'Vet QA'
            assert 'operatorId' not in args and args['p_id'] is None
            assert request(base, path, 'PUT', 'superadmin', valid)[:2] == (200, ROW)
            assert request(base, other, 'PUT', 'superadmin', valid)[0] == 404
            assert request(base, path, 'DELETE', 'superadmin')[0] == 409
            assert request(base, other, 'DELETE', 'superadmin')[0] == 204
            print('PASS: clinic CRUD, role gates, validation, JWT forwarding, 401/403/404/409.')
    finally:
        server.shutdown(); server.server_close()

if __name__ == '__main__': main()
