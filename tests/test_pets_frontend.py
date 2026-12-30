"""M05 browser smoke, mocked API only: no production mutations."""
import base64,json,pathlib,shutil,threading,time
from http.server import ThreadingHTTPServer,SimpleHTTPRequestHandler
from urllib.parse import urlparse
from playwright.sync_api import sync_playwright,expect
ROOT=pathlib.Path(__file__).resolve().parents[1]/'frontend/out'
UID='aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee'
CID='10000000-0000-0000-0000-000000000001'
STAFF_CID='10000000-0000-0000-0000-000000000002'
PET_ID='20000000-0000-0000-0000-000000000001'
INV='30000000-0000-0000-0000-000000000001'
def b64(o): return base64.urlsafe_b64encode(json.dumps(o).encode()).decode().rstrip('=')
TOKEN=b64({'alg':'HS256','typ':'JWT'})+'.'+b64({'sub':UID,'exp':int(time.time())+3600,'role':'authenticated','aud':'authenticated'})+'.test'
USER={'id':UID,'email':'family@example.invalid','aud':'authenticated','role':'authenticated','app_metadata':{},'user_metadata':{},'created_at':'2026-12-30T00:00:00Z'}
pets=[]; records=[]; calls=[]; accepted=False
class Handler(SimpleHTTPRequestHandler):
 def __init__(self,*a,**kw): super().__init__(*a,directory=str(ROOT),**kw)
 def log_message(self,*a): pass
 def result(self,data,status=200):
  raw=json.dumps(data).encode();self.send_response(status);self.send_header('Content-Type','application/json');self.send_header('Content-Length',str(len(raw)));self.end_headers();self.wfile.write(raw)
 def do_GET(self):
  path=urlparse(self.path).path
  if path=='/api/config': return self.result({'url':base,'publishableKey':'sb_publishable_test_only'})
  if path=='/api/me': return self.result({'id':UID,'email':USER['email'],'role':'client'})
  if path=='/api/branding': return self.result({'isWhiteLabel':False})
  if path=='/auth/v1/user': return self.result(USER)
  if path=='/api/account/context':
   memberships=[{'clinicId':CID,'clinicName':'Clínica familiar','role':'client'}]
   if accepted: memberships.append({'clinicId':STAFF_CID,'clinicName':'Clínica laboral','role':'veterinarian'})
   return self.result({'globalRole':'user','userId':UID,'memberships':memberships,'invitations':[] if accepted else [{'id':INV,'clinicId':STAFF_CID,'clinicName':'Clínica laboral','role':'veterinarian'}]})
  if path=='/api/pets': return self.result({'items':pets,'total':len(pets),'limit':20,'offset':0})
  if path==f'/api/clinics/{STAFF_CID}/patients':
   assert accepted
   p={'id':PET_ID,'name':'Toby','species':'Perro','breed':None,'age':3,'ageUnit':'years','preexistingConditions':True,'owner':{'id':UID,'email':'test@example.invalid','fullName':'Familia QA','phone':None}}
   return self.result({'items':[p],'total':1,'limit':20,'offset':0})
  if path==f'/api/clinics/{STAFF_CID}/patients/{PET_ID}/history':
   assert accepted
   return self.result({'items':records,'total':len(records),'limit':20,'offset':0})
  if path==f'/api/pets/{PET_ID}/history':
   return self.result({'items':[{k:v for k,v in r.items() if k not in ('internalNote','authorId')} for r in records],'total':len(records),'limit':20,'offset':0})
  if path.startswith('/api/'): return self.result({},404)
  return super().do_GET()
 def body(self): return json.loads(self.rfile.read(int(self.headers.get('Content-Length',0))) or '{}')
 def do_POST(self):
  global accepted
  data=self.body(); calls.append(('POST',self.path))
  if self.path.startswith('/auth/v1/token'): return self.result({'access_token':TOKEN,'token_type':'bearer','expires_in':3600,'expires_at':int(time.time())+3600,'refresh_token':'test-refresh','user':USER})
  assert self.headers['Authorization']=='Bearer '+TOKEN
  if self.path==f'/api/account/invitations/{INV}/accept':
   accepted=True; return self.result({'clinicId':STAFF_CID,'role':'veterinarian'})
  if self.path==f'/api/clinics/{STAFF_CID}/patients/{PET_ID}/history':
   assert accepted and data['kind']=='vaccination' and data['title']=='Vacuna QA' and data['familySummary']=='Indicaciones QA' and data['internalNote']=='Nota privada QA'
   r={'id':'50000000-0000-0000-0000-000000000001','clinicName':'Clínica laboral','authorName':'Profesional QA','createdAt':'2026-12-30T00:00:00Z',**data}
   records.append(r);return self.result(r,201)
  if self.path=='/api/pets':
   assert data['name']=='Luna' and data['preexistingConditions'] is False
   pets.append({'id':PET_ID,**data,'clinics':[]}); return self.result(pets[0],201)
  return self.result({},404)
 def do_PUT(self):
  assert self.headers['Authorization']=='Bearer '+TOKEN
  data=self.body();calls.append(('PUT',self.path))
  if self.path==f'/api/pets/{PET_ID}':
   pets[0].update(data);return self.result(pets[0])
  if self.path==f'/api/pets/{PET_ID}/clinics/{CID}':
   pets[0]['clinics']=[{'clinicId':CID,'clinicName':'Clínica familiar','isAvailable':True}];return self.result(pets[0])
  return self.result({},404)
 def do_DELETE(self):
  assert self.headers['Authorization']=='Bearer '+TOKEN
  calls.append(('DELETE',self.path))
  if self.path==f'/api/pets/{PET_ID}/clinics/{CID}':
   pets[0]['clinics']=[];return self.result(pets[0])
  if self.path==f'/api/pets/{PET_ID}':
   pets.clear();self.send_response(204);self.end_headers();return
  self.result({},404)
srv=ThreadingHTTPServer(('127.0.0.1',0),Handler);base='http://127.0.0.1:'+str(srv.server_address[1]);threading.Thread(target=srv.serve_forever,daemon=True).start()
try:
 with sync_playwright() as pw:
  chrome=shutil.which('google-chrome')
  browser=pw.chromium.launch(executable_path=chrome) if chrome else pw.chromium.launch()
  page=browser.new_page(viewport={'width':1440,'height':900}); errors=[];page.on('pageerror',lambda err:errors.append(str(err)));page.on('dialog',lambda d:d.accept())
  page.goto(base);page.get_by_label('Correo electrónico',exact=True).fill(USER['email']);page.get_by_label('Contraseña',exact=True).fill('fake-password');page.get_by_role('button',name='Iniciar sesión').click()
  expect(page.get_by_text('Invitaciones pendientes')).to_be_visible(timeout=15000)
  page.get_by_role('button',name='Aceptar invitación').click()
  expect(page.get_by_role('navigation').get_by_role('button',name='Pacientes',exact=True)).to_be_visible()
  page.get_by_role('navigation').get_by_role('button',name='Pacientes',exact=True).click()
  expect(page.get_by_role('heading',name='Toby')).to_be_visible()
  page.get_by_role('button',name='Ver historia clínica').click()
  expect(page.get_by_text('Todavía no hay registros clínicos')).to_be_visible()
  page.get_by_role('button',name='Registrar atención').click()
  page.get_by_label('Tipo de registro').select_option('vaccination')
  page.get_by_label('Nombre de la vacuna').fill('Vacuna QA')
  page.get_by_label('Resumen e indicaciones para la familia').fill('Indicaciones QA')
  page.get_by_label('Diagnóstico, tratamiento y notas internas (opcional)').fill('Nota privada QA')
  page.get_by_role('button',name='Guardar registro').click()
  expect(page.get_by_text('Nota privada QA',exact=True)).to_be_visible()
  page.set_viewport_size({'width':390,'height':844})
  assert page.evaluate('document.documentElement.scrollWidth <= window.innerWidth'), 'Clinical mobile overflow'
  page.set_viewport_size({'width':1440,'height':900})
  page.get_by_role('navigation').get_by_role('button',name='Mis mascotas').click()
  page.get_by_role('button',name='Agregar mascota').click()
  page.get_by_label('Nombre',exact=True).fill('Luna');page.get_by_label('Especie').fill('Perro');page.get_by_label('Edad',exact=True).fill('4')
  page.get_by_role('radio',name='No',exact=True).check()
  page.get_by_role('button',name='Guardar mascota').click()
  expect(page.get_by_role('heading',name='Luna')).to_be_visible()
  page.get_by_role('button',name='Ver historia clínica').click()
  expect(page.get_by_text('Indicaciones QA',exact=True)).to_be_visible()
  expect(page.get_by_text('Nota privada QA',exact=True)).to_have_count(0)
  expect(page.get_by_role('button',name='Registrar atención')).to_have_count(0)
  page.get_by_role('button',name='Cerrar historia').click()
  page.get_by_label('Compartir con una veterinaria').select_option(CID);page.get_by_role('button',name='Compartir ficha').click()
  expect(page.get_by_role('button',name='Desvincular')).to_be_visible()
  page.get_by_role('button',name='Editar').click();page.get_by_label('Nombre',exact=True).fill('Luna QA');page.get_by_role('button',name='Guardar mascota').click()
  expect(page.get_by_role('heading',name='Luna QA')).to_be_visible()
  page.reload();page.get_by_role('navigation').get_by_role('button',name='Mis mascotas').click()
  expect(page.get_by_role('heading',name='Luna QA')).to_be_visible()
  page.set_viewport_size({'width':390,'height':844})
  assert page.evaluate('document.documentElement.scrollWidth <= window.innerWidth'), page.evaluate('''() => [...document.querySelectorAll('body *')].filter(e => e.getBoundingClientRect().right > innerWidth + 1 && getComputedStyle(e).position !== 'fixed').slice(0,15).map(e => ({tag:e.tagName,cls:e.className,w:e.getBoundingClientRect().width,right:e.getBoundingClientRect().right}))''')
  page.get_by_role('button',name='Desvincular').click();expect(page.get_by_text('El perfil solo es visible para vos.')).to_be_visible()
  page.get_by_role('button',name='Archivar').click();expect(page.get_by_text('Todavía no hay mascotas cargadas')).to_be_visible()
  assert not errors,errors
  assert ('PUT',f'/api/pets/{PET_ID}/clinics/{CID}') in calls and ('DELETE',f'/api/pets/{PET_ID}') in calls
  print('PASS: M05 + M06 clinical registration, family-only summaries, persistence and mobile layout (mock API).')
  browser.close()
finally: srv.shutdown()
