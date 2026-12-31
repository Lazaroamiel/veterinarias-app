"""HTTP contract; actual authorization tested by m05_pets.sql."""
import json
import threading
from http.server import ThreadingHTTPServer
from test_auth import FakeSupabase, KEY, api
from test_branding import request

CID = 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee'
PID = '10000000-0000-0000-0000-000000000001'
PAYLOAD = {'name':'Luna','species':'Perro','breed':None,'age':4,'ageUnit':'years','preexistingConditions':False}
PET = {'id':PID,**PAYLOAD,'clinics':[]}

class Provider(FakeSupabase):
    calls=[]
    def do_POST(self):
        assert self.headers.get('apikey')==KEY
        token=self.headers.get('Authorization')
        assert token in ('Bearer client','Bearer admin','Bearer superadmin')
        data=json.loads(self.rfile.read(int(self.headers['Content-Length'])))
        self.calls.append((self.path,token,data))
        rpc=self.path.rsplit('/',1)[-1]
        status=200
        if rpc=='m09_pets':
            assert set(data)=={'p_action','p_pet_id','p_name','p_species','p_breed','p_age','p_age_unit','p_conditions','p_hostname','p_limit','p_offset'}
            assert data['p_hostname']=='turnos.vetra.example.invalid'
            action=data['p_action']
            if action=='list': result={'items':[PET],'total':1,'limit':data['p_limit'],'offset':data['p_offset']}
            elif action in ('create','update'):
                assert data['p_name']=='Luna' and data['p_conditions'] is False
                result=PET
            elif data['p_pet_id']!=PID: result=None
            else: result=PET
        elif rpc=='m05_patients':
            assert data['p_clinic_id']==CID
            if token!='Bearer admin': status,result=403,{'code':'42501'}
            elif data['p_pet_id']: result=PET if data['p_pet_id']==PID else None
            else: result={'items':[PET],'total':1,'limit':data['p_limit'],'offset':data['p_offset']}
        else: raise AssertionError(rpc)
        body=json.dumps(result).encode()
        self.send_response(status); self.send_header('Content-Type','application/json')
        self.send_header('Content-Length',str(len(body))); self.end_headers(); self.wfile.write(body)

def main():
    server=ThreadingHTTPServer(('127.0.0.1',0),Provider)
    threading.Thread(target=server.serve_forever,daemon=True).start()
    p='/api/pets'; detail=p+'/'+PID; patients='/api/clinics/'+CID+'/patients'
    try:
        with api(f'http://127.0.0.1:{server.server_address[1]}',KEY) as base:
            assert request(base,p)[0]==401
            assert request(base,p,token='client',host='turnos.vetra.example.invalid')[0]==200
            assert request(base,p+'?limit=101',token='client',host='turnos.vetra.example.invalid')[0]==400
            assert request(base,p,'POST','client',{**PAYLOAD,'age':101},host='turnos.vetra.example.invalid')[0]==400
            assert request(base,p,'POST','client',{**PAYLOAD,'preexistingConditions':None},host='turnos.vetra.example.invalid')[0]==400
            assert request(base,p,'POST','client',{**PAYLOAD,'name':' Luna ','ownerId':CID},host='turnos.vetra.example.invalid')==(201,PET)
            assert request(base,detail,'PUT','client',PAYLOAD,host='turnos.vetra.example.invalid')==(200,PET)
            assert request(base,detail,token='client',host='turnos.vetra.example.invalid')==(200,PET)
            assert request(base,detail+'/clinics/'+CID,'PUT','client',host='turnos.vetra.example.invalid')[0]==404
            assert request(base,detail+'/clinics/'+CID,'DELETE','client',host='turnos.vetra.example.invalid')[0]==404
            assert request(base,detail,'DELETE','client',host='turnos.vetra.example.invalid')[0]==204
            assert request(base,patients,token='client')[0]==403
            assert request(base,patients,token='superadmin')[0]==403
            assert request(base,patients+'?q=Luna&limit=20',token='admin')[0]==200
            assert request(base,patients+'/'+PID,token='admin')==(200,PET)
            assert request(base,patients+'/'+CID,token='admin')[0]==404
        print('PASS: M05 HTTP routing, input validation, caller-token RPC and error mappings')
    finally: server.shutdown(); server.server_close()
if __name__=='__main__': main()
