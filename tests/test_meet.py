"""HTTP contract for M08 (real database permission tests run separately)."""
import json, threading
from http.server import ThreadingHTTPServer
from test_auth import FakeSupabase, KEY, api
from test_branding import request
from test_appointments import CID, ID
LINK='https://meet.google.com/abc-defg-hij'
class Provider(FakeSupabase):
    def do_POST(self):
        assert self.headers.get('apikey')==KEY
        token=self.headers.get('Authorization')
        data=json.loads(self.rfile.read(int(self.headers['Content-Length'])))
        action=self.path.rsplit('/',1)[-1]
        status=200
        if action=='m08_connection':
            assert data=={'p_clinic_id':CID,'p_action':'status','p_sealed':None,'p_proof':None}
            status,result=(200,{'connected':False}) if token=='Bearer admin' else (403,{'code':'42501'})
        elif action=='m08_room':
            assert data=={'p_clinic_id':CID,'p_appointment_id':ID,'p_action':'publish','p_claim':None,'p_url':LINK,'p_proof':None}
            status,result=(200,{'id':ID,'meetingUrl':LINK}) if token=='Bearer admin' else (403,{'code':'42501'})
        else:raise AssertionError(action)
        raw=json.dumps(result).encode();self.send_response(status);self.send_header('Content-Type','application/json');self.send_header('Content-Length',str(len(raw)));self.end_headers();self.wfile.write(raw)
def main():
    server=ThreadingHTTPServer(('127.0.0.1',0),Provider);threading.Thread(target=server.serve_forever,daemon=True).start()
    p='/api/clinics/'+CID+'/appointments/'+ID+'/meeting'; conn='/api/clinics/'+CID+'/meet/connection'
    try:
        with api(f'http://127.0.0.1:{server.server_address[1]}',KEY) as base:
            assert request(base,p,'PUT',None,{'url':LINK})[0]==401
            for invalid in ['https://meet.google.com.evil.invalid/abc-defg-hij','javascript:alert(1)',LINK+'?x=y',LINK+'\n','http://meet.google.com/abc-defg-hij']:
                assert request(base,p,'PUT','admin',{'url':invalid})[0]==400,invalid
            assert request(base,p,'PUT','admin',{'url':LINK})==(200,{'id':ID,'meetingUrl':LINK})
            assert request(base,p,'PUT','client',{'url':LINK})[0]==403
            assert request(base,conn,token='admin')==(200,{'connected':False,'automatic':False,'origin':None})
            assert request(base,conn,token='client')[0]==403
            assert request(base,'/api/meet/status',token='admin')==(200,{'automatic':False})
            assert request(base,conn+'/start','POST','admin')[0]==503
            assert request(base,p+'/generate','POST','admin')[0]==503
        print('PASS M08 HTTP: authorization, URL validation, manual publication, disabled automatic mode')
    finally:server.shutdown();server.server_close()
if __name__=='__main__': main()
