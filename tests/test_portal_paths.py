"""HTTP path routing (& actual SQL permission checks in m09/m10 tests)."""
import json, threading
from http.server import ThreadingHTTPServer
from test_auth import FakeSupabase, KEY, api
from test_branding import request
A='aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee'; B='aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeef'
SA='clinic-a-abcdef123456'; SB='clinic-b-abcdef123456'
class Provider(FakeSupabase):
    def do_POST(self):
        assert self.headers.get('apikey')==KEY
        token=self.headers.get('Authorization')
        d=json.loads(self.rfile.read(int(self.headers['Content-Length'])))
        rpc=self.path.rsplit('/',1)[-1]; status=200
        if rpc=='m10_portal_branding':
            assert token is None
            slug=d['p_slug']
            data={'isWhiteLabel':True,'clinicId':A if slug==SA else B,'portalSlug':slug,'displayName':slug} if slug in (SA,SB) else None
        elif rpc in ('m09_account_context','m03_join_clinic','m09_pets'):
            assert token=='Bearer client'
            cid={f'portal:{SA}':A,f'portal:{SB}':B}.get(d['p_hostname'])
            if not cid: status,data=403,{'code':'42501'}
            elif rpc=='m09_account_context': data={'memberships':[{'clinicId':cid,'role':'client'}]}
            elif rpc=='m03_join_clinic': data={'clinicId':cid,'role':'client'}
            else: data={'items':[{'id':cid}],'total':1,'limit':50,'offset':0}
        elif rpc=='m05_patients':
            assert token=='Bearer admin' and d['p_clinic_id']==A
            data={'items':[],'total':0,'limit':50,'offset':0}
        else: raise AssertionError(rpc)
        raw=json.dumps(data).encode();self.send_response(status);self.send_header('Content-Type','application/json');self.send_header('Content-Length',str(len(raw)));self.end_headers();self.wfile.write(raw)
def main():
    server=ThreadingHTTPServer(('127.0.0.1',0),Provider);threading.Thread(target=server.serve_forever,daemon=True).start()
    try:
        with api(f'http://127.0.0.1:{server.server_address[1]}',KEY) as base:
            pa='/v/'+SA; pb='/v/'+SB
            assert request(base,pa+'/api/branding')[1]['clinicId']==A
            assert request(base,pb+'/api/branding')[1]['clinicId']==B
            assert request(base,'/v/does-not-exist/api/branding')[0]==404
            assert request(base,pa+'/api/account/context')[0]==401
            assert request(base,pa+'/api/account/context',token='client',forwarded='other.example.invalid')[1]['memberships'][0]['clinicId']==A
            assert request(base,pb+'/api/account/join-clinic','POST','client',{'clinicId':A})==(200,{'clinicId':B,'role':'client'})
            assert request(base,pa+'/api/pets',token='client')[1]['items'][0]['id']==A
            assert request(base,pb+'/api/pets',token='client')[1]['items'][0]['id']==B
            assert request(base,pa+'/api/clinics/'+B+'/patients',token='admin')[0]==403
            assert request(base,pa+'/api/clinics/'+A+'/patients',token='admin')[0]==200
            assert request(base,pa+'/api/platform/clinics',token='superadmin')[0]==403
            assert request(base,pa+'/api/branding',host='other.example.invalid')[0]==404
            assert request(base,'/v/Bad_Name/api/branding')[0]==404
            assert request(base,'/api/pets?portal='+SA,token='client')[0]==403
        print('PASS M10 HTTP: scoped API routes, no spoofed clinic, no cross-clinic or platform access')
    finally: server.shutdown();server.server_close()
if __name__=='__main__': main()
