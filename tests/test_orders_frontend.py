"""M13 UI smoke test against a mocked service, never production."""
import base64,json,pathlib,shutil,threading,time
from http.server import ThreadingHTTPServer,SimpleHTTPRequestHandler
from urllib.parse import urlparse
from playwright.sync_api import sync_playwright,expect
ROOT=pathlib.Path(__file__).resolve().parents[1]/'frontend/out'
UID='aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee'
CID='10000000-0000-0000-0000-000000000001'
PID='20000000-0000-0000-0000-000000000001'
OID='30000000-0000-0000-0000-000000000001'
PREFIX='/v/clinic-family-abcdef123456'
def b64(o):return base64.urlsafe_b64encode(json.dumps(o).encode()).decode().rstrip('=')
TOKEN=b64({'alg':'HS256','typ':'JWT'})+'.'+b64({'sub':UID,'exp':int(time.time())+3600,'role':'authenticated','aud':'authenticated'})+'.test'
USER={'id':UID,'email':'family@example.invalid','aud':'authenticated','role':'authenticated','app_metadata':{},'user_metadata':{},'created_at':'2026-12-30T00:00:00Z'}
manage=False; orders=[]; requests=[]
class Handler(SimpleHTTPRequestHandler):
 def __init__(self,*a,**kw):super().__init__(*a,directory=str(ROOT),**kw)
 def log_message(self,*a):pass
 def result(self,data,status=200):
  raw=json.dumps(data).encode();self.send_response(status);self.send_header('Content-Type','application/json');self.send_header('Content-Length',str(len(raw)));self.end_headers();self.wfile.write(raw)
 def normalize(self):
  if self.path in (PREFIX,PREFIX+'/'):self.path='/index.html'
  elif self.path.startswith(PREFIX+'/api/'):self.path=self.path[len(PREFIX):]
 def do_GET(self):
  self.normalize();path=urlparse(self.path).path
  if path=='/api/config':return self.result({'url':base,'publishableKey':'sb_publishable_test_only'})
  if path=='/api/me':return self.result({'id':UID,'email':USER['email'],'role':'client'})
  if path=='/api/branding':return self.result({'isWhiteLabel':True,'clinicId':CID,'displayName':'Clínica QA'})
  if path=='/auth/v1/user':return self.result(USER)
  if path=='/api/account/context':return self.result({'globalRole':'user','userId':UID,'memberships':[{'clinicId':CID,'clinicName':'Clínica QA','role':'owner' if manage else 'client'}],'invitations':[]})
  if path==f'/api/clinics/{CID}/store/products':
   product={'id':PID,'name':'Collar QA','category':'Accesorios','priceCents':10000,'currency':'ARS','description':'','available':True}
   if manage:product.update(stock=2,published=True,revision=1)
   return self.result({'items':[product],'total':1,'limit':20,'offset':0})
  if path==f'/api/clinics/{CID}/store/orders':
   data=[dict(o,clientName='Familia QA',clientEmail=USER['email']) if manage else o for o in orders]
   return self.result({'items':data,'total':len(data),'limit':20,'offset':0})
  if path.startswith('/api/'):return self.result({},404)
  return super().do_GET()
 def do_POST(self):
  self.normalize();d=json.loads(self.rfile.read(int(self.headers.get('Content-Length',0))) or '{}')
  if self.path.startswith('/auth/v1/token'):return self.result({'access_token':TOKEN,'token_type':'bearer','expires_in':3600,'expires_at':int(time.time())+3600,'refresh_token':'test-refresh','user':USER})
  assert self.headers['Authorization']=='Bearer '+TOKEN
  if self.path==f'/api/clinics/{CID}/store/orders':
   requests.append(d)
   assert d['items']==[{'productId':PID,'priceCents':10000,'quantity':2}]
   if len(requests)==1:
    orders.append({'id':OID,'status':'pending','totalCents':20000,'currency':'ARS','createdAt':'2026-12-31T00:00:00Z','items':[dict(d['items'][0],name='Collar QA')]})
    return self.result({},503)
   assert requests[0]==requests[1];return self.result(orders[0],201)
  if self.path==f'/api/clinics/{CID}/store/orders/{OID}/status':
   assert manage and d=={'status':'ready'}
   orders[0]['status']='ready';return self.result(orders[0])
  return self.result({},404)
srv=ThreadingHTTPServer(('127.0.0.1',0),Handler);base='http://127.0.0.1:'+str(srv.server_address[1]);threading.Thread(target=srv.serve_forever,daemon=True).start()
def login(page):
 page.goto(base+PREFIX);page.get_by_label('Correo electrónico',exact=True).fill(USER['email']);page.get_by_label('Contraseña',exact=True).fill('fake-password');page.get_by_role('button',name='Iniciar sesión').click()
try:
 with sync_playwright() as pw:
  chrome=shutil.which('google-chrome') or shutil.which('chromium')
  browser=pw.chromium.launch(executable_path=chrome) if chrome else pw.chromium.launch()
  page=browser.new_page(viewport={'width':1440,'height':900});errors=[];page.on('pageerror',lambda err:errors.append(str(err)))
  login(page)
  page.get_by_role('button',name='Tienda',exact=True).click()
  page.get_by_role('button',name='Agregar al carrito').click()
  page.get_by_role('button',name='Agregar al carrito').click()
  expect(page.get_by_label('Cantidad de Collar QA')).to_have_value('2')
  page.get_by_role('button',name='Confirmar pedido sin pago').click()
  expect(page.get_by_role('button',name='Reintentar el mismo pedido')).to_be_visible()
  expect(page.get_by_label('Cantidad de Collar QA')).to_be_disabled()
  page.reload()
  page.get_by_role('button',name='Tienda',exact=True).click()
  page.get_by_role('button',name='Reintentar el mismo pedido').click()
  expect(page.get_by_text('Pedido #30000000')).to_be_visible()
  expect(page.locator('.store-order').get_by_text('Pendiente',exact=True)).to_be_visible()
  assert len(orders)==1 and len(requests)==2
  assert not errors,errors
  page.close()
  manage=True
  page=browser.new_page(viewport={'width':1440,'height':900})
  login(page)
  page.get_by_role('button',name='Productos',exact=True).click()
  page.get_by_role('button',name='Pedidos',exact=True).click()
  expect(page.get_by_text('Familia QA',exact=True)).to_be_visible()
  page.get_by_role('button',name='Marcar listo para retirar').click()
  expect(page.locator('.store-order').get_by_text('Listo para retirar',exact=True)).to_be_visible()
  browser.close()
 print('PASS M13 UI cart, persistent idempotent retry, order history and staff transitions')
finally:srv.shutdown();srv.server_close()
