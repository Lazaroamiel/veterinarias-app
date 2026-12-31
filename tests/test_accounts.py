"""New account API: routing, auth, RPC request contract and errors.
Actual membership authorization is also tested by supabase/tests/m03_memberships.sql.
"""
import json
import threading
from http.server import ThreadingHTTPServer
from test_auth import FakeSupabase, KEY, USER_ID, api
from test_branding import request

CID = 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee'
INV = '10000000-0000-0000-0000-000000000001'
HOST = 'turnos.vetra.example.invalid'
CTX = {'userId': USER_ID, 'email': 'test@example.invalid', 'globalRole':'user',
       'memberships':[{'clinicId':CID,'clinicName':'Vetra','role':'owner'}], 'invitations':[]}
INVITE = {'id':INV,'clinicId':CID,'email':'person@example.invalid','role':'veterinarian','status':'pending'}

class Provider(FakeSupabase):
    calls = []
    def do_POST(self):
        assert self.headers.get('apikey') == KEY
        payload = json.loads(self.rfile.read(int(self.headers['Content-Length'])))
        token = self.headers.get('Authorization')
        self.calls.append((self.path, token, payload))
        rpc = self.path.rsplit('/',1)[-1]
        assert token in ('Bearer client','Bearer admin','Bearer superadmin')
        status = 200
        if rpc == 'm09_account_context':
            assert payload == {'p_hostname':None}
            data = CTX
        elif rpc == 'm09_accept_invitation':
            assert payload == {'p_hostname':None,'p_invitation_id':INV}
            data = {'clinicId':CID,'role':'veterinarian'}
        elif rpc == 'm03_join_clinic':
            assert list(payload.keys()) == ['p_hostname']
            data = {'clinicId':CID,'role':'client'} if payload['p_hostname']==HOST else None
        elif rpc == 'm03_invites':
            action = payload['p_action']
            if token == 'Bearer admin': status, data = 403, {'code':'42501'}
            elif action == 'list': data = [INVITE]
            elif action == 'create':
                assert payload['p_clinic_id'] == CID
                if payload['p_email'] == 'duplicate@example.invalid': status, data = 409, {'code':'PT409'}
                elif payload['p_role'] == 'owner' and token != 'Bearer superadmin': status, data = 403, {'code':'42501'}
                else: data = {**INVITE,'email':payload['p_email'],'role':payload['p_role']}
            elif action == 'accept':
                assert payload['p_clinic_id'] is None and payload['p_email'] is None and payload['p_role'] is None
                data = {'clinicId':CID,'role':'veterinarian'} if payload['p_invitation_id']==INV else None
            elif action == 'cancel': data = INVITE if payload['p_invitation_id']==INV else None
            else: raise AssertionError(action)
        elif rpc == 'm03_team':
            assert payload['p_clinic_id']==CID
            if token == 'Bearer admin': status,data=403,{'code':'42501'}
            elif payload['p_action']=='list': data=[{'userId':USER_ID,'role':'owner','isActive':True}]
            else: data={'userId':payload['p_user_id'],'isActive':False}
        else: raise AssertionError(rpc)
        body = json.dumps(data).encode()
        self.send_response(status); self.send_header('Content-Type','application/json')
        self.send_header('Content-Length',str(len(body))); self.end_headers(); self.wfile.write(body)

def main():
    server=ThreadingHTTPServer(('127.0.0.1',0),Provider)
    threading.Thread(target=server.serve_forever,daemon=True).start()
    account='/api/account'; clinic='/api/clinics/'+CID
    try:
        with api(f'http://127.0.0.1:{server.server_address[1]}',KEY) as base:
            assert request(base,account+'/context')[0]==401
            assert request(base,account+'/context',token='client')==(200,CTX)
            assert request(base,account+'/join-clinic','POST','client',host='veterinarias-app.onrender.com',forwarded=HOST)[0]==404
            assert request(base,account+'/join-clinic','POST','client',host=HOST.upper())==(200,{'clinicId':CID,'role':'client'})
            assert request(base,account+'/join-clinic','POST','client',host='unknown.example.invalid',forwarded=HOST)[0]==404
            assert request(base,clinic+'/invitations','POST','client',{'email':'wrong','role':'superadmin'})[0]==400
            assert request(base,clinic+'/invitations','POST','client',{'email':'person@example.invalid','role':'owner'})[0]==403
            assert request(base,clinic+'/invitations','POST','superadmin',{'email':'owner@example.invalid','role':'owner'})[0]==201
            assert request(base,clinic+'/invitations','POST','client',{'email':' PERSON@EXAMPLE.INVALID ','role':'veterinarian'})==(201,INVITE)
            assert request(base,clinic+'/invitations','POST','client',{'email':'duplicate@example.invalid','role':'veterinarian'})[0]==409
            assert request(base,clinic+'/invitations',token='admin')[0]==403
            assert request(base,clinic+'/invitations',token='client')==(200,[INVITE])
            assert request(base,account+'/invitations/'+INV+'/accept','POST','client')==(200,{'clinicId':CID,'role':'veterinarian'})
            assert request(base,clinic+'/invitations/'+INV,'DELETE','client')[0]==204
            assert request(base,clinic+'/team',token='client')[0]==200
            assert request(base,clinic+'/team',token='admin')[0]==403
            assert request(base,clinic+'/team/'+USER_ID,'DELETE','client')[0]==204
        print('PASS: account context, verified JWT forwarding, host-derived client join, invitation and team API contract.')
    finally: server.shutdown(); server.server_close()
if __name__=='__main__': main()
