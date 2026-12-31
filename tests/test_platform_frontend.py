"""Browser smoke test with a local fake API; never contacts Supabase or Render."""
import json, pathlib, threading, time, base64, shutil
from http.server import ThreadingHTTPServer, SimpleHTTPRequestHandler
from urllib.parse import urlparse,parse_qs
from playwright.sync_api import sync_playwright,expect
ROOT=pathlib.Path(__file__).resolve().parents[1]/'frontend/out'
CID='aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee'; UID='cccccccc-bbbb-aaaa-dddd-eeeeeeeeeeee'
def b64(o): return base64.urlsafe_b64encode(json.dumps(o).encode()).decode().rstrip('=')
TOKEN=b64({'alg':'HS256','typ':'JWT'})+'.'+b64({'sub':UID,'exp':int(time.time())+3600,'role':'authenticated','aud':'authenticated'})+'.test'
USER={'id':UID,'email':'admin@example.invalid','aud':'authenticated','role':'authenticated','app_metadata':{'role':'superadmin'},'user_metadata':{},'created_at':'2026-12-30T00:00:00Z'}
BRAND={'displayName':'Vet del Parque','portalSlug':'vet-del-parque-abcdef123456','logoUrl':None,'faviconUrl':None,'primaryColor':'#7547AA','secondaryColor':'#E8DBF4'}
state={'id':CID,'name':'Vet del Parque','address':'Av. Central 100','phone':'1234','email':'contacto@example.invalid','displayName':'Vet del Parque','portalSlug':'vet-del-parque-abcdef123456','logoUrl':None,'isActive':True,'createdAt':'2026-12-30T00:00:00Z','ownerCount':0,'pendingOwnerCount':1,'staffCount':0,'clientCount':0,'activeDomainCount':0,'pendingDomainCount':1,'depositAmount':0,'reviewMinutes':30,'paymentMinutes':60,'branding':BRAND,'owners':[],'ownerInvitations':[{'id':CID,'email':'owner@example.invalid','status':'pending','createdAt':'2026-12-30T00:00:00Z','expiresAt':'2027-01-06T00:00:00Z'}],'domains':[{'hostname':'vet.example.invalid','status':'pending','verifiedAt':None,'createdAt':'2026-12-30T00:00:00Z'}],'events':[{'action':'provisioned','actorId':UID,'reason':None,'createdAt':'2026-12-30T00:00:00Z'}]}
calls=[]
class Handler(SimpleHTTPRequestHandler):
 def __init__(self,*a,**kw): super().__init__(*a,directory=str(ROOT),**kw)
 def log_message(self,*a): pass
 def result(self,data,status=200):
  raw=json.dumps(data).encode();self.send_response(status);self.send_header('Content-Type','application/json');self.send_header('Content-Length',str(len(raw)));self.end_headers();self.wfile.write(raw)
 def do_GET(self):
  p=urlparse(self.path); path=p.path
  if path=='/api/config': return self.result({'url':base,'publishableKey':'sb_publishable_test_only'})
  if path=='/api/branding': return self.result({'isWhiteLabel':False})
  if path=='/api/me': return self.result({'id':UID,'email':USER['email'],'role':'superadmin'})
  if path=='/api/account/context': return self.result({'globalRole':'superadmin','userId':UID,'email':USER['email'],'memberships':[],'invitations':[]})
  if path=='/api/platform/clinics':
   q=parse_qs(p.query);status=q.get('status',['all'])[0];items=[state] if (status=='all' or (status=='active')==state['isActive']) else [];return self.result({'items':items,'total':len(items),'limit':int(q.get('limit',['10'])[0]),'offset':0})
  if path.startswith('/api/platform/clinics/'):return self.result(state)
  if path=='/auth/v1/user':return self.result(USER)
  return super().do_GET()
 def do_POST(self):
  n=int(self.headers.get('Content-Length',0));data=json.loads(self.rfile.read(n) or b'{}');calls.append((self.path,data))
  if self.path.startswith('/auth/v1/token'):return self.result({'access_token':TOKEN,'token_type':'bearer','expires_in':3600,'expires_at':int(time.time())+3600,'refresh_token':'test-refresh','user':USER})
  if self.path=='/api/platform/clinics':
   assert self.headers['Authorization']=='Bearer '+TOKEN;assert data['ownerEmail']=='new@example.invalid' and data.get('requestId')
   state.update(data['clinic']);state['displayName']=state['name'];return self.result(state,201)
  return self.result({})
 def do_PUT(self):
  data=json.loads(self.rfile.read(int(self.headers['Content-Length'])));calls.append((self.path,data))
  if self.path.endswith('/status'):
   assert data['reason']=='Prueba';state['isActive']=data['isActive'];return self.result(state)
  return self.result(state)
srv=ThreadingHTTPServer(('127.0.0.1',0),Handler);base='http://127.0.0.1:'+str(srv.server_address[1]);threading.Thread(target=srv.serve_forever,daemon=True).start()
with sync_playwright() as pw:
 chrome=shutil.which("google-chrome")
 browser=pw.chromium.launch(executable_path=chrome) if chrome else pw.chromium.launch()
 page=browser.new_page(viewport={'width':1440,'height':900}); errors=[];page.on('pageerror',lambda err:errors.append(str(err)))
 page.goto(base);page.get_by_label('Correo electrónico',exact=True).fill(USER['email']);page.get_by_label('Contraseña',exact=True).fill('fake-password');page.get_by_role('button',name='Iniciar sesión').click()
 expect(page.get_by_role('heading',name='Tu plataforma')).to_be_visible(timeout=15000)
 expect(page.get_by_role('button',name='Abrir ficha de Vet del Parque')).to_be_visible()
 
 page.get_by_role('button',name='Abrir ficha de Vet del Parque').click();expect(page.get_by_role('heading',name='Vet del Parque')).to_be_visible()
 expect(page.get_by_role('link',name='Abrir portal')).to_have_attribute('href',base+'/v/vet-del-parque-abcdef123456')
 page.get_by_role('button',name='Propietarios',exact=True).click();expect(page.get_by_text('owner@example.invalid')).to_be_visible()
 page.get_by_role('button',name='Marca y dominios').click();expect(page.get_by_text('vet.example.invalid')).to_be_visible()
 expect(page.get_by_role('button',name='Activar dominio')).to_be_disabled()
 page.get_by_role('button',name='Suspender clínica').click();page.get_by_label('Motivo del cambio').fill('Prueba');page.get_by_role('button',name='Confirmar suspensión').click()
 expect(page.get_by_role('button',name='Reactivar clínica')).to_be_visible()
 page.get_by_role('button',name='Veterinarias',exact=True).click();expect(page.get_by_role('heading',name='Veterinarias',exact=True)).to_be_visible()
 page.get_by_role('button',name='Nueva veterinaria',exact=True).first.click()
 page.get_by_label('Nombre de la veterinaria').fill('Nueva Clínica');page.get_by_label('Dirección').fill('Calle 9');page.get_by_label('Teléfono').fill('123456');page.get_by_label('Correo del propietario').fill('new@example.invalid')
 page.get_by_role('button',name='Crear veterinaria').click();expect(page.get_by_role('heading',name='Nueva Clínica')).to_be_visible()
 page.set_viewport_size({'width':390,'height':844});page.get_by_role('button',name='Veterinarias',exact=True).click();expect(page.get_by_role('button',name='Abrir ficha de Nueva Clínica')).to_be_visible()
 
 assert page.evaluate('document.documentElement.scrollWidth <= window.innerWidth'), 'mobile overflow'
 assert any(p.endswith('/status') for p,d in calls) and any(p=='/api/platform/clinics' for p,d in calls)
 assert not errors, errors
 print('PASS: login, directory, clinic details, owner/domain views, suspension, provisioning, responsive layout; mocked API.')
 browser.close()
srv.shutdown()
