"""M06 HTTP transport contract. SQL tests validate the real permissions."""
import json, threading
from http.server import ThreadingHTTPServer
from test_auth import FakeSupabase, KEY, api
from test_branding import request

CID='aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee'
PID='10000000-0000-0000-0000-000000000001'
INPUT={'kind':'vaccination','occurredOn':'2020-01-01','title':'Vacuna QA','familySummary':'Resumen QA','internalNote':'Privado QA','followUpOn':'2020-02-01'}
PUBLIC={'id':PID,'clinicId':CID,'clinicName':'QA','authorName':'Vet QA',**{k:v for k,v in INPUT.items() if k!='internalNote'}}
PRIVATE={**PUBLIC,'internalNote':'Privado QA','authorId':CID}
class Provider(FakeSupabase):
    def do_POST(self):
        assert self.headers.get('apikey')==KEY
        token=self.headers.get('Authorization')
        body=json.loads(self.rfile.read(int(self.headers['Content-Length'])))
        action=self.path.rsplit('/',1)[-1]
        status=200
        if action in ('m09_family_history','m09_staff_history'):
            assert set(body)=={'p_pet_id','p_limit','p_offset', 'p_hostname' if action=='m09_family_history' else 'p_clinic_id'}
            if action=='m09_family_history':
                assert body['p_hostname']=='turnos.vetra.example.invalid'
            body.setdefault('p_clinic_id',None)
            if body['p_pet_id']!=PID: result=None
            elif body['p_clinic_id'] and token!='Bearer admin': status,result=403,{'code':'42501'}
            else:
                assert body['p_clinic_id'] in (None,CID)
                result={'items':[PRIVATE if body['p_clinic_id'] else PUBLIC],'total':1,'limit':body['p_limit'],'offset':body['p_offset']}
        elif action=='m06_record':
            assert set(body)=={'p_clinic_id','p_pet_id','p_kind','p_occurred_on','p_title','p_family_summary','p_internal_note','p_follow_up_on'}
            assert body['p_pet_id']==PID and body['p_clinic_id']==CID
            if token!='Bearer admin': status,result=403,{'code':'42501'}
            else:
                assert body['p_title']=='Vacuna QA' and body['p_occurred_on']=='2020-01-01' and body['p_internal_note']=='Privado QA'
                result=PRIVATE
        else: raise AssertionError(action)
        raw=json.dumps(result).encode();self.send_response(status);self.send_header('Content-Type','application/json');self.send_header('Content-Length',str(len(raw)));self.end_headers();self.wfile.write(raw)

def main():
    server=ThreadingHTTPServer(('127.0.0.1',0),Provider)
    threading.Thread(target=server.serve_forever,daemon=True).start()
    family='/api/pets/'+PID+'/history'; staff='/api/clinics/'+CID+'/patients/'+PID+'/history'
    try:
        with api(f'http://127.0.0.1:{server.server_address[1]}',KEY) as base:
            assert request(base,family)[0]==401
            status,body=request(base,family,token='client',host='turnos.vetra.example.invalid')
            assert status==200 and body['items']==[PUBLIC]
            assert request(base,family+'?limit=101',token='client')[0]==400
            assert request(base,staff,token='client')[0]==403
            assert request(base,staff,token='superadmin')[0]==403
            assert request(base,staff,token='admin')[1]['items']==[PRIVATE]
            assert request(base,staff,'POST','client',INPUT)[0]==403
            assert request(base,staff,'POST','admin',{**INPUT,'kind':'bad'})[0]==400
            assert request(base,staff,'POST','admin',{**INPUT,'familySummary':' '})[0]==400
            assert request(base,staff,'POST','admin',{**INPUT,'followUpOn':'2019-01-01'})[0]==400
            assert request(base,staff,'POST','admin',{**INPUT,'title':' Vacuna QA ','authorId':PID})==(201,PRIVATE)
            assert request(base,family,'POST','client',INPUT)[0]==405
            assert request(base,staff,'PUT','admin',INPUT)[0]==405
            assert request(base,staff,'DELETE','admin')[0]==405
        print('PASS M06: HTTP validation, authenticated RPC, immutable clinical history')
    finally: server.shutdown();server.server_close()
if __name__=='__main__': main()
