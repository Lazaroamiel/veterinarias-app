"""HTTP contract for the platform API using a deterministic provider.
Database permissions, lifecycle and atomicity also have SQL tests.
"""
import json
import threading
from http.server import ThreadingHTTPServer
from test_auth import FakeSupabase, KEY, api
from test_branding import request

CID = 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee'
RID = '10000000-0000-0000-0000-000000000001'
HOST = 'turnos.vetra.example.invalid'
DETAIL = {'id': CID, 'name':'Vetra', 'isActive': True, 'owners':[], 'domains':[{'hostname':HOST,'status':'pending'}]}
INPUT = {'requestId':RID, 'clinic':{'name':' Vetra ', 'address':' QA ', 'phone':'123'},
         'ownerEmail':' OWNER@EXAMPLE.INVALID ', 'hostname':HOST.upper(), 'branding':{'primaryColor':'#123456'}}

class Provider(FakeSupabase):
    calls = []
    def do_POST(self):
        assert self.headers.get('Authorization') == 'Bearer superadmin'
        assert self.headers.get('apikey') == KEY
        data = json.loads(self.rfile.read(int(self.headers['Content-Length'])))
        self.calls.append((self.path,data))
        status, result = 200, DETAIL
        if self.path.endswith('/m04_platform_overview'):
            if data['p_clinic_id'] is None:
                assert data['p_status']=='active' and data['p_query']=='Vetra' and data['p_limit']==10 and data['p_offset']==0
                result = {'items':[DETAIL],'total':1,'limit':10,'offset':0}
            elif data['p_clinic_id']!=CID: result=None
        elif self.path.endswith('/m04_provision_clinic'):
            assert data['p_request_id']==RID and data['p_clinic']['name']=='Vetra'
            assert data['p_clinic']['address']=='QA' and data['p_owner_email']=='owner@example.invalid'
            assert data['p_branding']['primaryColor']=='#123456'
            if data['p_hostname']=='duplicate.example.invalid': status,result=409,{'code':'PT409'}
            else: assert data['p_hostname']==HOST
        elif self.path.endswith('/m04_set_clinic_status'):
            assert data['p_clinic_id']==CID and data['p_is_active'] is False and data['p_reason']=='QA'
            result={**DETAIL,'isActive':False}
        else: raise AssertionError(self.path)
        raw=json.dumps(result).encode()
        self.send_response(status); self.send_header('Content-Type','application/json')
        self.send_header('Content-Length',str(len(raw))); self.end_headers(); self.wfile.write(raw)

def main():
    server=ThreadingHTTPServer(('127.0.0.1',0),Provider)
    threading.Thread(target=server.serve_forever,daemon=True).start()
    p='/api/platform/clinics'; c=p+'/'+CID
    try:
        with api(f'http://127.0.0.1:{server.server_address[1]}',KEY) as base:
            for token,status in [(None,401),('client',403),('admin',403),('unknown',403)]:
                assert request(base,p,token=token)[0]==status
                assert request(base,p,'POST',token,INPUT)[0]==status
                assert request(base,c+'/status','PUT',token,{'isActive':False,'reason':'QA'})[0]==status
            assert not Provider.calls
            assert request(base,p+'?status=wrong',token='superadmin')[0]==400
            assert request(base,p+'?limit=101',token='superadmin')[0]==400
            assert request(base,p+'?offset=-1',token='superadmin')[0]==400
            assert request(base,p+'?status=active&q=Vetra&limit=10',token='superadmin')==(200,{'items':[DETAIL],'total':1,'limit':10,'offset':0})
            assert request(base,c,token='superadmin')==(200,DETAIL)
            assert request(base,p+'/'+RID,token='superadmin')[0]==404
            for invalid in [{**INPUT,'requestId':None},{**INPUT,'clinic':None},{**INPUT,'ownerEmail':'bad'},
                {**INPUT,'hostname':'https://bad.example.invalid'},{**INPUT,'branding':{'primaryColor':'red'}}]:
                assert request(base,p,'POST','superadmin',invalid)[0]==400
            assert request(base,p,'POST','superadmin',INPUT)==(201,DETAIL)
            assert request(base,p,'POST','superadmin',{**INPUT,'hostname':'duplicate.example.invalid'})[0]==409
            assert request(base,c+'/status','PUT','superadmin',{'isActive':False})[0]==400
            assert request(base,c+'/status','PUT','superadmin',{'reason':'QA'})[0]==400
            assert request(base,c+'/status','PUT','superadmin',{'isActive':False,'reason':' QA '})==(200,{**DETAIL,'isActive':False})
        print('PASS: platform routes, strict superadmin authorization, validation, RPC contracts and lifecycle.')
    finally: server.shutdown(); server.server_close()
if __name__=='__main__': main()
