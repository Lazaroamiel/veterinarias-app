"""Offline HTTP checks for catalog tenant routing, validation, role enforcement and safe shapes."""
import json, threading
from http.server import ThreadingHTTPServer
from test_auth import FakeSupabase, KEY, api
from test_branding import request
A='aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee'; B='aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeef'
ID='88888888-8888-8888-8888-888888888888'
SA='clinic-a-abcdef123456'; SB='clinic-b-abcdef123456'
HOST='veterinarias-app.onrender.com'
BODY={'name':'Collar A','category':'Accesorios','description':'','priceCents':123400,'stock':3,'published':True,'revision':None}
class Provider(FakeSupabase):
    calls=0
    def do_POST(self):
        assert self.headers.get('apikey')==KEY
        token=self.headers.get('Authorization')
        d=json.loads(self.rfile.read(int(self.headers['Content-Length'])))
        rpc=self.path.rsplit('/',1)[-1]; status=200
        if rpc=='m10_portal_branding':
            assert token is None
            slug=d['p_slug']
            result={'isWhiteLabel':True,'clinicId':A if slug==SA else B,'portalSlug':slug,'displayName':slug} if slug in (SA,SB) else None
        elif rpc=='m12_store':
            Provider.calls+=1
            action=d['p_action']
            cid=d['p_clinic_id']; host=d['p_hostname']
            if token=='Bearer client' and (action!='list' or host!='portal:'+SA or cid!=A):
                status,result=403,{'code':'42501'}
            elif token=='Bearer admin' and cid!=A:
                status,result=403,{'code':'42501'}
            else:
                product={'id':ID,'name':'Collar A','category':'Accesorios','description':'','priceCents':123400,'currency':'ARS','available':True}
                if token=='Bearer admin':product.update(stock=3,published=True,revision=1)
                if action=='list':
                    assert d['p_limit']==20 and d['p_offset']==0
                    result={'items':[product],'total':1,'limit':20,'offset':0}
                else:
                    assert token=='Bearer admin' and d['p_price_cents']==123400 and d['p_stock']==3 and d['p_published'] is True
                    if action=='update':
                        if d['p_revision']!=1:status,result=409,{'code':'PT409'}
                        else:result=dict(product,revision=2)
                    else:
                        assert action=='create' and d['p_revision'] is None
                        result=product
        else:raise AssertionError(rpc)
        raw=json.dumps(result).encode();self.send_response(status);self.send_header('Content-Type','application/json');self.send_header('Content-Length',str(len(raw)));self.end_headers();self.wfile.write(raw)
def main():
    server=ThreadingHTTPServer(('127.0.0.1',0),Provider);threading.Thread(target=server.serve_forever,daemon=True).start()
    try:
        with api(f'http://127.0.0.1:{server.server_address[1]}',KEY) as base:
            path='/api/clinics/'+A+'/store/products'; portal='/v/'+SA+path
            assert request(base,path,host=HOST)[0]==401
            assert request(base,path,token='client',host=HOST)[0]==403
            assert request(base,'/v/'+SB+path,token='client',host=HOST)[0]==403
            status,result=request(base,portal,token='client',host=HOST)
            assert status==200 and 'stock' not in result['items'][0] and 'published' not in result['items'][0]
            assert request(base,portal,'POST','client',BODY,host=HOST)[0]==403
            assert request(base,path+'?limit=101',token='admin',host=HOST)[0]==400
            assert request(base,path,'POST','admin',dict(BODY,priceCents=-1),host=HOST)[0]==400
            assert request(base,path,'POST','admin',dict(BODY,priceCents=1.25),host=HOST)[0]==400
            assert request(base,path,'PUT','admin',BODY,host=HOST)[0] in (400,405)
            assert request(base,path,'POST','admin',BODY,host=HOST)[0]==201
            assert request(base,path+'/'+ID,'PUT','admin',dict(BODY,revision=1),host=HOST)[1]['revision']==2
            assert request(base,path+'/'+ID,'PUT','admin',dict(BODY,revision=2),host=HOST)[0]==409
            assert request(base,'/api/clinics/'+B+'/store/products',token='admin',host=HOST)[0]==403
        print('PASS M12 HTTP: authenticated tenant catalog, validated input, client read-only projection, stale updates.')
    finally:server.shutdown();server.server_close()
if __name__=='__main__':main()
