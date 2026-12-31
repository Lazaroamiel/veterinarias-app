"""HTTP contract for M07. Real authorization is covered by SQL, concurrency in CI."""
import json, threading
from http.server import ThreadingHTTPServer
from test_auth import FakeSupabase, KEY, api
from test_branding import request
from datetime import datetime, timezone, timedelta
CID='aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee'; ID='10000000-0000-0000-0000-000000000001'
START=(datetime.now(timezone.utc)+timedelta(days=2)).isoformat()
END=(datetime.now(timezone.utc)+timedelta(days=3)).isoformat()
from urllib.parse import urlencode
RANGE='?'+urlencode({'from':START,'to':END})
SLOT={'providerId':ID,'startsAt':START,'minutes':30,'count':3,'modality':'virtual'}
class Provider(FakeSupabase):
    def do_POST(self):
        assert self.headers.get('apikey')==KEY
        token=self.headers.get('Authorization')
        assert token in ('Bearer client','Bearer admin','Bearer superadmin')
        d=json.loads(self.rfile.read(int(self.headers['Content-Length'])))
        action=self.path.rsplit('/',1)[-1]
        status=200
        if action=='m09_my_appointments':
            assert set(d)=={'p_from','p_to','p_hostname'} and d['p_hostname']=='turnos.vetra.example.invalid'
            result=[]
        elif action=='m07_providers':
            assert d=={'p_clinic_id':CID}; result=[{'id':ID,'name':'QA'}]
        elif action=='m07_slots':
            assert d['p_clinic_id']==CID and d['p_provider_id'] is None;result=[]
        elif action=='m07_publish':
            assert d['p_clinic_id']==CID and d['p_provider_id']==ID and d['p_count']==3 and d['p_minutes']==30
            if token!='Bearer admin':status,result=403,{'code':'42501'}
            else:result={'count':3}
        elif action=='m07_reserve':
            assert d=={'p_clinic_id':CID,'p_slot_id':ID,'p_pet_id':ID}
            status,result=(200,{'id':ID,'status':'pending'}) if token=='Bearer client' else (409,{'code':'PT409'})
        elif action=='m07_transition':
            assert d['p_appointment_id']==ID and d['p_clinic_id']==CID
            result={'id':ID,'status':'confirmed' if d['p_action']=='confirm' else 'cancelled'}
        elif action=='m07_withdraw':
            assert d=={'p_clinic_id':CID,'p_slot_id':ID};result={'id':ID,'withdrawn':True}
        else:raise AssertionError(action)
        raw=json.dumps(result).encode();self.send_response(status);self.send_header('Content-Type','application/json');self.send_header('Content-Length',str(len(raw)));self.end_headers();self.wfile.write(raw)
def main():
    server=ThreadingHTTPServer(('127.0.0.1',0),Provider); threading.Thread(target=server.serve_forever,daemon=True).start()
    p='/api/clinics/'+CID+'/schedule'; slot=p+'/slots/'+ID
    try:
        with api(f'http://127.0.0.1:{server.server_address[1]}',KEY) as base:
            assert request(base,p+'/providers')[0]==401
            assert request(base,p+'/providers',token='admin')[0]==200
            assert request(base,p+'/slots'+RANGE,token='client')==(200,[])
            assert request(base,p+'/slots',token='client')[0]==400
            assert request(base,p+'/slots','POST','admin',{**SLOT,'minutes':5})[0]==400
            assert request(base,p+'/slots','POST','admin',{**SLOT,'startsAt':'9999-12-31T00:00:00Z'})[0]==400
            assert request(base,p+'/slots','POST','admin',SLOT)==(201,{'count':3})
            assert request(base,p+'/slots','POST','client',SLOT)[0]==403
            assert request(base,slot+'/reserve','POST','client',{})[0]==400
            assert request(base,slot+'/reserve','POST','client',{'petId':ID})==(201,{'id':ID,'status':'pending'})
            assert request(base,slot+'/reserve','POST','admin',{'petId':ID})[0]==409
            assert request(base,slot,'DELETE','admin')[0]==204
            assert request(base,'/api/appointments'+RANGE,token='client',host='turnos.vetra.example.invalid')==(200,[])
            assert request(base,'/api/clinics/'+CID+'/appointments/'+ID+'/confirm','POST','admin')[0]==200
            assert request(base,'/api/clinics/'+CID+'/appointments/'+ID+'/bad','POST','admin')[0]==400
        print('PASS M07 HTTP: range, routing, authenticated provider, validation and conflict mapping')
    finally:server.shutdown();server.server_close()
if __name__=='__main__': main()
