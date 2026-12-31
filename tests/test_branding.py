"""HTTP contract and role checks with a mocked Supabase provider."""
import json
import threading
import urllib.error
import urllib.request
from http.server import ThreadingHTTPServer
from test_auth import FakeSupabase, KEY, api

CID = 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee'
HOST = 'turnos.vetra.example.invalid'
BRAND = {'isWhiteLabel': True, 'clinicId': CID, 'hostname': HOST, 'displayName': 'Vetra',
         'logoUrl': None, 'faviconUrl': None, 'primaryColor': '#123456', 'secondaryColor': None}
DOMAIN = {'hostname': HOST, 'clinicId': CID, 'status': 'pending', 'verifiedAt': None}

class Provider(FakeSupabase):
    calls = []
    def do_POST(self):
        assert self.headers.get('apikey') == KEY
        body = json.loads(self.rfile.read(int(self.headers['Content-Length'])))
        token = self.headers.get('Authorization')
        self.calls.append((self.path, token, body))
        if self.path == '/rest/v1/rpc/wl_resolve_branding':
            assert token is None
            status, result = 200, BRAND if body['p_hostname'] == HOST else None
        else:
            assert self.path == '/rest/v1/rpc/wl_manage' and token == 'Bearer superadmin'
            assert body['p_clinic_id'] == CID
            action = body['p_action']
            status, result = 200, BRAND if action.endswith('Branding') else DOMAIN
            if action == 'listDomains': result = [DOMAIN]
            if action == 'registerDomain' and body['p_hostname'] == 'duplicate.example.invalid': status, result = 409, {'code': 'PT409'}
            if action == 'activateDomain': result = {**DOMAIN, 'status': 'active'}
        data = json.dumps(result).encode()
        self.send_response(status); self.send_header('Content-Type','application/json'); self.send_header('Content-Length', str(len(data)))
        self.end_headers(); self.wfile.write(data)

def request(base, path, method='GET', token=None, body=None, host=None, forwarded=None):
    headers = {'X-Role': 'superadmin'}
    if token: headers['Authorization'] = 'Bearer ' + token
    if host: headers['Host'] = host
    if forwarded: headers['X-Forwarded-Host'] = forwarded
    if body is not None: headers['Content-Type'] = 'application/json'
    req = urllib.request.Request(base+path, method=method, headers=headers, data=json.dumps(body).encode() if body is not None else None)
    try:
        with urllib.request.urlopen(req, timeout=5) as res:
            raw = res.read(); return res.status, json.loads(raw) if raw else None
    except urllib.error.HTTPError as e: return e.code, None

def main():
    server = ThreadingHTTPServer(('127.0.0.1',0), Provider)
    threading.Thread(target=server.serve_forever,daemon=True).start()
    path = '/api/clinics/'+CID
    try:
        with api(f'http://127.0.0.1:{server.server_address[1]}',KEY) as base:
            assert request(base,'/api/branding',host='veterinarias-app.onrender.com') == (200,{'isWhiteLabel':False})
            assert request(base,'/api/branding',host=HOST.upper(),token='client') == (200,BRAND)
            assert Provider.calls[-1][1] is None and Provider.calls[-1][2]['p_hostname'] == HOST
            assert request(base,'/api/branding',host='unknown.example.invalid',forwarded=HOST) == (200,{'isWhiteLabel':False})
            assert request(base,path+'/branding',token='superadmin',host='unknown.example.invalid',forwarded=HOST)[0] == 403
            assert request(base,'/api/clinics/aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeef/patients',token='admin',host=HOST)[0] == 403
            assert request(base,'/api/platform/clinics',token='superadmin',host=HOST)[0] == 403
            assert request(base,path+'/branding')[0] == 401
            assert request(base,path+'/domains',token='admin')[0] == 403
            assert request(base,path+'/branding','PUT','client',{'displayName':'Wrong'})[0] == 403
            assert request(base,path+'/branding','PUT','superadmin',{'primaryColor':'red'})[0] == 400
            assert request(base,path+'/branding','PUT','superadmin',{'logoUrl':'javascript:alert(1)'})[0] == 400
            assert request(base,path+'/branding','PUT','superadmin',{'displayName':'Vetra','primaryColor':'#123456'}) == (200,BRAND)
            assert request(base,path+'/domains','POST','superadmin',{'hostname':'https://bad.example.invalid'})[0] == 400
            assert request(base,path+'/domains','POST','superadmin',{'hostname':'duplicate.example.invalid'})[0] == 409
            assert request(base,path+'/domains','POST','superadmin',{'hostname':HOST.upper()}) == (200,DOMAIN)
            assert request(base,path+'/domains',token='superadmin') == (200,[DOMAIN])
            assert request(base,path+'/domains/'+HOST+'/activate','POST','superadmin',{'confirmedInRender':False})[0] == 400
            assert request(base,path+'/domains/'+HOST+'/activate','POST','superadmin',{'confirmedInRender':True})[0] == 200
            assert request(base,path+'/domains/'+HOST,'DELETE','superadmin')[0] == 204
            print('PASS: public branding, exact request Host, no JWT forwarded, superadmin management, validation and state transitions.')
    finally: server.shutdown(); server.server_close()
if __name__ == '__main__': main()
