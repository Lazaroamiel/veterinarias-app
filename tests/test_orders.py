"""M13 HTTP boundary: fake Supabase only."""
import json, threading
from http.server import ThreadingHTTPServer
from test_auth import FakeSupabase, KEY, api
from test_branding import request
from test_store import A,B,ID,SA,SB,HOST
REQ='11111111-1111-4111-8111-111111111111'
LINE={'productId':ID,'priceCents':123400,'quantity':2}
BODY={'requestId':REQ,'items':[LINE]}
ORDER={'id':REQ,'status':'pending','currency':'ARS','totalCents':246800,'items':[dict(LINE,name='Collar')]}
class Provider(FakeSupabase):
    def do_POST(self):
        assert self.headers.get('apikey')==KEY
        token=self.headers.get('Authorization')
        d=json.loads(self.rfile.read(int(self.headers['Content-Length'])))
        rpc=self.path.rsplit('/',1)[-1]; status=200
        if rpc=='m10_portal_branding':
            slug=d['p_slug'];result={'isWhiteLabel':True,'clinicId':A if slug==SA else B,'portalSlug':slug,'displayName':slug}
        elif rpc=='m13_orders':
            action=d['p_action']
            assert d['p_clinic_id']==A
            if token=='Bearer client' and (d['p_hostname']!='portal:'+SA or (action=='transition' and d['p_status']!='cancelled')):
                status,result=403,{'code':'42501'}
            elif action=='list':
                assert d['p_limit']==20 and d['p_offset']==0
                result={'items':[ORDER],'total':1,'limit':20,'offset':0}
            elif action=='create':
                assert token=='Bearer client' and d['p_request_id']==REQ and d['p_items']==[LINE]
                result=ORDER
            else:
                assert d['p_order_id']==REQ
                if d['p_status']=='completed':status,result=409,{'code':'PT409'}
                else:result=dict(ORDER,status=d['p_status'])
        else:raise AssertionError(rpc)
        raw=json.dumps(result).encode();self.send_response(status);self.send_header('Content-Type','application/json');self.send_header('Content-Length',str(len(raw)));self.end_headers();self.wfile.write(raw)
def main():
    server=ThreadingHTTPServer(('127.0.0.1',0),Provider);threading.Thread(target=server.serve_forever,daemon=True).start()
    try:
        with api(f'http://127.0.0.1:{server.server_address[1]}',KEY) as base:
            path='/api/clinics/'+A+'/store/orders'; portal='/v/'+SA+path
            assert request(base,path,host=HOST)[0]==401
            assert request(base,path,token='client',host=HOST)[0]==403
            assert request(base,'/v/'+SB+path,token='client',host=HOST)[0]==403
            assert request(base,portal,token='client',host=HOST)[0]==200
            for bad in ([],[LINE,LINE],[dict(LINE,quantity=0)],[dict(LINE,priceCents=-1)],[None]):
                assert request(base,portal,'POST','client',dict(BODY,items=bad),host=HOST)[0]==400
            assert request(base,portal,'POST','client',BODY,host=HOST)==(201,ORDER)
            assert request(base,portal+'/'+REQ+'/status','POST','client',{'status':'ready'},host=HOST)[0]==403
            assert request(base,path+'/'+REQ+'/status','POST','admin',{'status':'ready'},host=HOST)[1]['status']=='ready'
            assert request(base,path+'/'+REQ+'/status','POST','admin',{'status':'completed'},host=HOST)[0]==409
            assert request(base,portal+'/'+REQ+'/status','POST','client',{'status':'cancelled'},host=HOST)[1]['status']=='cancelled'
            assert request(base,path+'?limit=51',token='admin',host=HOST)[0]==400
        print('PASS M13 HTTP: routing, validation, order state and conflicts')
    finally:server.shutdown();server.server_close()
if __name__=='__main__':main()
