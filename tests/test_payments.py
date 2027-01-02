"""Offline integration: test-only OAuth, orders and signed webhook with fake providers."""
import base64, hashlib, hmac, json, os, time, threading, urllib.request, urllib.error
from datetime import datetime, timezone, timedelta
from http.server import ThreadingHTTPServer
from urllib.parse import urlparse, parse_qs
from unittest.mock import patch
from test_auth import FakeSupabase, KEY, api
from test_branding import request

CID='aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee'
OTHER='aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeef'
APPT='77777777-7777-7777-7777-777777777777'
ORDER='88888888-8888-8888-8888-888888888888'
HOST='veterinarias-app.onrender.com'
PORTAL='/v/test-clinic-abcdef123456'
SECRET='fake-webhook-signature-for-tests-only'
PROOF='x'*48
MP_ORDER='ORDTST01KS5AJ6HTK2HRQ3XJ3C2JCKP9'
CHECKOUT='https://www.mercadopago.com.ar/checkout/v1/redirect?order_id='+MP_ORDER
ACCESS='APP_USR-mock-test-access-token'
class Provider(FakeSupabase):
    sealed=None
    order_calls=0
    record_calls=0
    reconcile_calls=0
    read_calls=0
    observed_status='processed'
    observed_detail='accredited'
    observed_paid='20000.00'
    observed_transactions=None
    live=False
    oauth_seller=456
    identity_seller=456
    identity_test=True
    oauth_access=ACCESS
    payment_live=False
    published=False
    def reply(self,status,result):
        data=json.dumps(result).encode()
        self.send_response(status);self.send_header('Content-Type','application/json');self.send_header('Content-Length',str(len(data)));self.end_headers();self.wfile.write(data)
    def order(self):
        return dict(id=MP_ORDER,user_id="456",type="online",processing_mode="manual",country_code="ARG",currency="ARS",external_reference=ORDER,total_amount="20000.00",marketplace_fee="1000.00",integration_data={"application_id":"test-client"})
    def do_GET(self):
        if self.path=='/users/me':
            assert self.headers.get('Authorization')=='Bearer '+ACCESS
            assert self.headers.get('x-test-token') is None
            self.reply(200,{'id':Provider.identity_seller,'country_id':'AR','tags':['test_user'] if Provider.identity_test else ['normal']})
        elif self.path=='/v1/orders/'+MP_ORDER:
            assert self.headers.get('Authorization')=='Bearer '+ACCESS
            assert self.headers.get('x-test-token')=='true'
            Provider.read_calls+=1
            payload=dict(self.order(),live_mode=Provider.payment_live,last_updated_date=datetime.now(timezone.utc).isoformat(),status=Provider.observed_status,status_detail=Provider.observed_detail)
            if Provider.observed_paid is not None:payload['total_paid_amount']=Provider.observed_paid
            if Provider.observed_transactions is not None:payload['transactions']=Provider.observed_transactions
            self.reply(200,payload)
        else:super().do_GET()
    def do_POST(self):
        if self.headers.get('Transfer-Encoding','').lower()=='chunked':
            raw=b''
            while True:
                n=int(self.rfile.readline().strip().split(b';')[0],16)
                if not n:
                    self.rfile.readline()
                    break
                raw+=self.rfile.read(n);self.rfile.read(2)
            d=json.loads(raw)
        else:d=json.loads(self.rfile.read(int(self.headers['Content-Length'])))
        token=self.headers.get('Authorization')
        if self.path=='/oauth/token':
            assert 'test_token' not in d and d['code']=='test-code' and d['code_verifier']
            assert self.headers.get('x-test-token') is None
            reply={'access_token': Provider.oauth_access,'user_id':Provider.oauth_seller,'expires_in':3600}
            if Provider.live is not None:reply['live_mode']=Provider.live
            self.reply(200,reply);return
        if self.path=='/v1/orders':
            assert token=='Bearer '+ACCESS and d['marketplace_fee']=='1000.00' and d['total_amount']=='20000.00' and d['items'][0]['unit_price']=='20000.00'
            assert d['external_reference']==ORDER and d['type']=='online' and d['processing_mode']=='manual' and d['payer']['email']=='test@testuser.com'
            assert self.headers.get('X-Idempotency-Key')==ORDER and d['expiration_time'].startswith('PT')
            assert 'external_code' not in d['items'][0] and len(d['external_reference'])==36
            assert self.headers.get('x-test-token')=='true'
            Provider.order_calls+=1
            self.reply(201,dict(self.order(),checkout_url=CHECKOUT,status='created'));return
        assert self.headers.get('apikey')==KEY
        rpc=self.path.rsplit('/',1)[-1]
        if rpc=='m10_portal_branding':
            self.reply(200,{'clinicId':CID,'isWhiteLabel':True,'displayName':'QA','portalSlug':'test-clinic-abcdef123456'});return
        assert d['p_proof']==PROOF and d['p_clinic_id']==CID
        if rpc=='m11_test_history':
            if token!='Bearer admin':self.reply(403,{});return
            self.reply(200,{'orders':[],'hasMore':False});return
        action=d['p_action']
        if rpc=='m11_test_owner':
            if token!='Bearer admin':self.reply(403,{});return
            if action=='connect':
                assert d['p_sealed'] and ACCESS not in d['p_sealed'] and d['p_seller']=='456'
                Provider.sealed=d['p_sealed']
            self.reply(200,{'connected':Provider.sealed is not None,'priceCents':2000000,'feeBps':500})
        elif rpc=='m11_test_order':
            if token!='Bearer client':self.reply(403,{});return
            if action=='claim' and not Provider.published:
                assert d['p_expected_cents']==2000000
                self.reply(200,{'claim':ORDER,'sellerId':'456','sealedGrant':Provider.sealed,'amountCents':2000000,'feeCents':100000,
                    'expiresAt':(datetime.now(timezone.utc)+timedelta(minutes=10)).isoformat()});return
            if action=='publish':
                assert d['p_order_id']==ORDER and d['p_url']==CHECKOUT and d['p_provider_order']==MP_ORDER
                Provider.published=True
            self.reply(200,{'id':ORDER,'providerOrderId':MP_ORDER if Provider.published else None,'status':'checkout' if Provider.published else 'unpaid','amountCents':2000000,'url':CHECKOUT if Provider.published else None,'available':not Provider.published})
        elif rpc=='m11_test_event':
            assert token is None
            if action=='grant': self.reply(200,{'sellerId':'456','sealedGrant':Provider.sealed});return
            assert d['p_order_id']==ORDER and d['p_provider_order']==MP_ORDER and d['p_amount_cents']==2000000 and d['p_fee_cents']==100000 and d['p_paid_cents']==(0 if Provider.observed_paid in (None,'0.00') else 2000000) and d['p_status']==('created' if Provider.observed_status=='created' else 'expired' if Provider.observed_status in ('canceled','expired','failed') else 'approved')
            if action=='record': Provider.record_calls+=1
            elif action=='reconcile': Provider.reconcile_calls+=1
            else:raise AssertionError(action)
            self.reply(200,{'recorded':True})
        else:raise AssertionError(rpc)
def webhook(base,bad=False):
    rid='test-request'; ts=str(int(time.time()))
    sig=hmac.new(SECRET.encode(),f'id:{MP_ORDER.lower()};request-id:{rid};ts:{ts};'.encode(),hashlib.sha256).hexdigest()
    req=urllib.request.Request(base+'/api/payments/mercadopago/webhook?data.id='+MP_ORDER+'&type=order',method='POST',data=b'{}',
        headers={'Host':HOST,'x-request-id':rid,'x-signature':f'ts={ts},v1={sig if not bad else "0"*64}'})
    try:
        with urllib.request.urlopen(req,timeout=8) as r:return r.status
    except urllib.error.HTTPError as e:return e.code
def main():
    server=ThreadingHTTPServer(('127.0.0.1',0),Provider);threading.Thread(target=server.serve_forever,daemon=True).start()
    p=PORTAL+'/api/clinics/'+CID+'/payments'; url=f'http://127.0.0.1:{server.server_address[1]}'
    try:
        with api(url,KEY) as base:
            assert request(base,p+'/availability',token='client',host=HOST)==(200,{'enabled':False})
            assert request(base,p+'/history',token='admin',host=HOST)[0]==503
            assert request(base,p+'/appointments/'+APPT+'/checkout','POST','client',{'priceCents':2000000},host=HOST)[0]==503
        conf={'Mode':'test','TestClinicId':CID,'Origin':'https://'+HOST,'BackendProof':PROOF,'WebhookSecret':SECRET,
            'EncryptionKey':base64.b64encode(b'a'*32).decode(),'ClientId':'test-client','ClientSecret':'fake-secret','DevelopmentApiBase':url,'ExpectedTestSellerId':'456'}
        with patch.dict(os.environ,{'Payments__'+k:v for k,v in conf.items()}),api(url,KEY) as base:
            def call(path,method='GET',token='admin',body=None):return request(base,p+path,method,token,body,host=HOST)
            assert call('/availability')[1]['enabled'] is True
            assert call('/history')==(200,{'orders':[],'hasMore':False})
            assert call('/history',token='client')[0]==403
            assert request(base,PORTAL+'/api/clinics/'+OTHER+'/payments/history',token='admin',host=HOST)[0]==403
            assert call('/connection/start','POST','client')[0]==403
            assert request(base,PORTAL+'/api/clinics/'+OTHER+'/payments/settings',token='admin',host=HOST)[0]==403
            code,state=call('/connection/start','POST')[1]['url'],None
            state=parse_qs(urlparse(code).query)['state'][0]
            assert call('/connection/finish','POST',body={'code':'test-code','state':'bad'})[0]==400
            Provider.live=True
            Provider.identity_test=False
            assert call('/connection/finish','POST',body={'code':'test-code','state':state})[0]==503
            Provider.identity_test=True
            Provider.identity_seller=999
            assert call('/connection/finish','POST',body={'code':'test-code','state':state})[0]==503
            Provider.identity_seller=456
            Provider.oauth_access='TEST-legacy-credential'
            assert call('/connection/finish','POST',body={'code':'test-code','state':state})[0]==503
            Provider.oauth_access=ACCESS
            assert call('/connection/finish','POST',body={'code':'test-code','state':state})[0]==200
            Provider.live=None
            Provider.oauth_seller=999
            assert call('/connection/finish','POST',body={'code':'test-code','state':state})[0]==503
            Provider.live=False
            assert call('/connection/finish','POST',body={'code':'test-code','state':state})[0]==503
            Provider.oauth_seller=456
            assert call('/connection/finish','POST',body={'code':'test-code','state':state})[0]==200
            Provider.live=None
            assert call('/connection/finish','POST',body={'code':'test-code','state':state})[0]==200
            Provider.live='false'
            assert call('/connection/finish','POST',body={'code':'test-code','state':state})[0]==503
            Provider.live=False
            path='/appointments/'+APPT+'/checkout'
            assert call(path,'POST','client',{'priceCents':-1})[0]==400
            status,result=call(path,'POST','client',{'priceCents':2000000})
            assert status==200 and result['url']==CHECKOUT and 'sealedGrant' not in result
            assert call(path,'POST','client',{'priceCents':2000000})[0]==200 and Provider.order_calls==1
            refresh='/appointments/'+APPT+'/refresh'
            assert call(refresh,'POST','admin')[0]==403 and Provider.read_calls==0
            Provider.observed_status='created';Provider.observed_detail='created';Provider.observed_paid=None
            status,result=call(refresh,'POST','client')
            assert status==200 and result['status']=='checkout' and 'providerOrderId' not in result and 'sealedGrant' not in result
            assert Provider.reconcile_calls==1 and Provider.record_calls==0 and Provider.order_calls==1
            Provider.observed_status='processed';Provider.observed_detail='accredited';Provider.observed_paid='20000.00'
            assert webhook(base,True)==401 and Provider.record_calls==0
            Provider.payment_live=True
            assert webhook(base)==503 and Provider.record_calls==0
            Provider.payment_live=False
            assert webhook(base)==200 and Provider.record_calls==1
            # A terminal order without transactions may omit the paid amount; never infer approval.
            for terminal in ('canceled','expired','failed'):
                Provider.observed_status=terminal;Provider.observed_detail=terminal;Provider.observed_paid=None
                assert webhook(base)==200
            assert Provider.record_calls==4
            Provider.observed_transactions={'payments':[{'id':'PAYTEST'}]}
            assert webhook(base)==503 and Provider.record_calls==4
            Provider.observed_transactions=None
            Provider.observed_status='processed';Provider.observed_detail='accredited'
            assert webhook(base)==503 and Provider.record_calls==4
        # The test seller pin is mandatory even before starting OAuth.
        without_pin={k:v for k,v in conf.items() if k!='ExpectedTestSellerId'}
        with patch.dict(os.environ,{'Payments__'+k:v for k,v in without_pin.items()}),api(url,KEY) as base:
            assert request(base,p+'/availability',token='client',host=HOST)==(200,{'enabled':False})
            assert request(base,p+'/connection/start','POST','admin',host=HOST)[0]==503
        print('PASS M11 HTTP: disabled default, scoped owner OAuth, pinned test seller, strict test token, order fee, deduplication, HMAC and verified test order.')
    finally:server.shutdown();server.server_close()
if __name__=='__main__':main()
