"""M05 browser smoke, mocked API only: no production mutations."""
import base64,json,pathlib,shutil,threading,time
from datetime import datetime,timezone,timedelta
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
pets=[]; records=[]; calls=[]; accepted=False; family_mode=False
provider='40000000-0000-0000-0000-000000000001'
slot_id='60000000-0000-0000-0000-000000000001'
staff_slot_id='60000000-0000-0000-0000-000000000002'
app_id='70000000-0000-0000-0000-000000000001'
staff_app_id='70000000-0000-0000-0000-000000000002'
future=(datetime.now(timezone.utc)+timedelta(days=2)).replace(hour=12,minute=0,second=0,microsecond=0)
future_end=future+timedelta(minutes=30)
def slot(sid):
 return {'id':sid,'providerId':provider,'providerName':'Vet QA','startsAt':future.isoformat(),'endsAt':future_end.isoformat(),'modality':'virtual','availability':'available'}
def appointment(aid,cid,sl,pet):
 return {'id':aid,'slotId':sl,'clinicId':cid,'clinicName':'Clínica familiar' if cid==CID else 'Clínica laboral','petId':PET_ID,'petName':pet,'providerName':'Vet QA','startsAt':future.isoformat(),'endsAt':future_end.isoformat(),'modality':'virtual','status':'pending','reviewUntil':(datetime.now(timezone.utc)+timedelta(minutes=30)).isoformat()}
family_appointments=[]; staff_slots=[]
class Handler(SimpleHTTPRequestHandler):
 def __init__(self,*a,**kw): super().__init__(*a,directory=str(ROOT),**kw)
 def log_message(self,*a): pass
 def result(self,data,status=200):
  raw=json.dumps(data).encode();self.send_response(status);self.send_header('Content-Type','application/json');self.send_header('Content-Length',str(len(raw)));self.end_headers();self.wfile.write(raw)
 def normalize(self):
  prefix='/v/clinic-family-abcdef123456'
  if self.path==prefix or self.path==prefix+'/':
   self.path='/index.html'
  elif self.path.startswith(prefix+'/api/'):
   self.path=self.path[len(prefix):]
 def do_GET(self):
  self.normalize()
  path=urlparse(self.path).path
  if path=='/api/config': return self.result({'url':base,'publishableKey':'sb_publishable_test_only'})
  if path=='/api/me': return self.result({'id':UID,'email':USER['email'],'role':'client'})
  if path=='/api/branding': return self.result({'isWhiteLabel':True,'clinicId':CID,'displayName':'Clínica familiar'} if family_mode else {'isWhiteLabel':False})
  if path=='/auth/v1/user': return self.result(USER)
  if path=='/api/account/context':
   memberships=[{'clinicId':CID,'clinicName':'Clínica familiar','role':'client'}] if family_mode else []
   if accepted and not family_mode: memberships.append({'clinicId':STAFF_CID,'clinicName':'Clínica laboral','role':'veterinarian'})
   return self.result({'globalRole':'user','userId':UID,'memberships':memberships,'invitations':[] if accepted or family_mode else [{'id':INV,'clinicId':STAFF_CID,'clinicName':'Clínica laboral','role':'veterinarian'}]})
  if path=='/api/account/client-profile': return self.result({'fullName':'Familia QA','phone':None})
  if path=='/api/pets': return self.result({'items':pets,'total':len(pets),'limit':20,'offset':0})
  if path==f'/api/clinics/{STAFF_CID}/patients':
   assert accepted
   p={'id':PET_ID,'name':'Toby','species':'Perro','breed':None,'age':3,'ageUnit':'years','preexistingConditions':True,'owner':{'id':UID,'email':'test@example.invalid','fullName':'Familia QA','phone':None}}
   return self.result({'items':[p],'total':1,'limit':20,'offset':0})
  if path==f'/api/clinics/{STAFF_CID}/patients/{PET_ID}/history':
   assert accepted
   return self.result({'items':records,'total':len(records),'limit':20,'offset':0})
  if path==f'/api/pets/{PET_ID}/history':
   return self.result({'items':[],'total':0,'limit':20,'offset':0})
  if path==f'/api/clinics/{STAFF_CID}/schedule/providers':
   return self.result([{'id':provider,'name':'Vet QA'}])
  if path==f'/api/clinics/{STAFF_CID}/schedule/slots':
   return self.result(staff_slots)
  if path==f'/api/clinics/{CID}/schedule/slots':
   return self.result([slot(slot_id)] if not any(a['status']=='pending' for a in family_appointments) else [])
  if path=='/api/meet/status': return self.result({"automatic":False})
  if path==f'/api/clinics/{STAFF_CID}/meet/connection': return self.result({"connected":False,"automatic":False,"origin":None})
  if path=='/api/appointments':
   return self.result(family_appointments)
  if path.startswith('/api/'): return self.result({},404)
  return super().do_GET()
 def body(self): return json.loads(self.rfile.read(int(self.headers.get('Content-Length',0))) or '{}')
 def do_POST(self):
  self.normalize()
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
  if self.path==f'/api/clinics/{STAFF_CID}/schedule/slots':
   assert accepted and data['providerId']==provider and data['count']==2 and data['modality']=='virtual'
   a=appointment(staff_app_id,STAFF_CID,staff_slot_id,'Toby')
   staff_slots.append({**slot(staff_slot_id),'availability':'reserved','appointment':{**a,'clientName':'Familia QA'}})
   return self.result({'count':2},201)
  if self.path==f'/api/clinics/{STAFF_CID}/appointments/{staff_app_id}/confirm':
   staff_slots[0]['appointment']['status']='confirmed';return self.result(staff_slots[0]['appointment'])
  if self.path==f'/api/clinics/{CID}/schedule/slots/{slot_id}/reserve':
   assert data=={'petId':PET_ID}
   a=appointment(app_id,CID,slot_id,pets[0]['name']);family_appointments.append(a);return self.result(a,201)
  if self.path==f'/api/clinics/{CID}/appointments/{app_id}/cancel':
   family_appointments[0].update(status='cancelled',meetingUrl=None);return self.result(family_appointments[0])
  if self.path=='/api/pets':
   assert data['name']=='Luna' and data['preexistingConditions'] is False
   pets.append({'id':PET_ID,**data,'clinics':[{'clinicId':CID,'clinicName':'Clínica familiar','isAvailable':True}]}); return self.result(pets[0],201)
  return self.result({},404)
 def do_PUT(self):
  self.normalize()
  assert self.headers['Authorization']=='Bearer '+TOKEN
  data=self.body();calls.append(('PUT',self.path))
  if self.path==f'/api/clinics/{STAFF_CID}/appointments/{staff_app_id}/meeting':
   assert data=={'url':'https://meet.google.com/abc-defg-hij'}
   staff_slots[0]['appointment']['meetingUrl']=data['url'];return self.result(staff_slots[0]['appointment'])
  if self.path==f'/api/pets/{PET_ID}':
   pets[0].update(data);return self.result(pets[0])
  if self.path==f'/api/pets/{PET_ID}/clinics/{CID}':
   pets[0]['clinics']=[{'clinicId':CID,'clinicName':'Clínica familiar','isAvailable':True}];return self.result(pets[0])
  return self.result({},404)
 def do_DELETE(self):
  self.normalize()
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
  page.get_by_role('navigation').get_by_role('button',name='Agenda',exact=True).click()
  expect(page.get_by_role('button',name='Publicar disponibilidad')).to_be_enabled()
  page.get_by_role('button',name='Publicar disponibilidad').click()
  page.get_by_label('Modalidad',exact=True).select_option('virtual')
  page.get_by_label('Fecha y hora de inicio').fill(future.strftime('%Y-%m-%dT%H:%M'))
  page.get_by_label('Cantidad de horarios consecutivos').fill('2')
  page.get_by_role('button',name='Publicar horarios').click()
  expect(page.get_by_text('Horarios publicados.')).to_be_visible()
  expect(page.get_by_role('button',name='Confirmar turno')).to_be_visible()
  page.get_by_role('button',name='Confirmar turno').click()
  expect(page.get_by_text('Confirmado',exact=True)).to_be_visible()
  expect(page.get_by_text('Videollamada pendiente')).to_be_visible()
  page.get_by_label('Enlace de Google Meet').fill('https://meet.google.com.evil.invalid/abc-defg-hij')
  expect(page.get_by_role('button',name='Guardar enlace')).to_be_disabled()
  page.get_by_label('Enlace de Google Meet').fill('https://meet.google.com/abc-defg-hij')
  page.get_by_role('button',name='Guardar enlace').click()
  expect(page.get_by_role('link',name='Ingresar a videollamada')).to_have_attribute('href','https://meet.google.com/abc-defg-hij')
  page.set_viewport_size({'width':390,'height':844})
  assert page.evaluate('document.documentElement.scrollWidth <= window.innerWidth'), 'Staff agenda mobile overflow'
  page.set_viewport_size({'width':1440,'height':900})
  # Simulate opening the family's separate clinic portal (the real API scopes by hostname).
  family_mode=True
  page.goto(base+"/v/clinic-family-abcdef123456")
  expect(page.get_by_role('navigation').get_by_role('button',name='Pacientes',exact=True)).to_have_count(0)
  page.get_by_role('navigation').get_by_role('button',name='Mis mascotas').click()
  page.get_by_role('button',name='Agregar mascota').click()
  page.get_by_label('Nombre',exact=True).fill('Luna');page.get_by_label('Especie').fill('Perro');page.get_by_label('Edad',exact=True).fill('4')
  page.get_by_role('radio',name='No',exact=True).check()
  page.get_by_role('button',name='Guardar mascota').click()
  expect(page.get_by_role('heading',name='Luna')).to_be_visible()
  page.get_by_role('button',name='Ver historia clínica').click()
  expect(page.get_by_text('Todavía no hay registros clínicos')).to_be_visible()
  expect(page.get_by_text('Indicaciones QA',exact=True)).to_have_count(0)
  expect(page.get_by_text('Nota privada QA',exact=True)).to_have_count(0)
  expect(page.get_by_role('button',name='Registrar atención')).to_have_count(0)
  page.get_by_role('button',name='Cerrar historia').click()
  expect(page.get_by_role('button',name='Compartir ficha')).to_have_count(0)
  page.get_by_role('navigation').get_by_role('button',name='Mis turnos',exact=True).click()
  page.get_by_role('button',name='Solicitar turno').click()
  expect(page.get_by_role('radio',name=__import__('re').compile('Vet QA'))).to_be_visible()
  page.get_by_role('radio',name=__import__('re').compile('Vet QA')).check()
  page.set_viewport_size({'width':390,'height':844})
  assert page.evaluate('document.documentElement.scrollWidth <= window.innerWidth'), 'Booking mobile overflow'
  page.get_by_role('button',name='Confirmar solicitud').click()
  expect(page.get_by_text('Pendiente de confirmación',exact=True)).to_be_visible()
  expect(page.get_by_role('link',name='Ingresar a videollamada')).to_have_count(0)
  family_appointments[0].update(status='confirmed',meetingUrl='https://meet.google.com/xyz-abcd-efg')
  page.get_by_role('navigation').get_by_role('button',name='Consultas',exact=True).click()
  expect(page.get_by_role('heading',name='Consultas virtuales')).to_be_visible()
  page.get_by_role('button',name=__import__('re').compile('Luna.*Confirmado')).click()
  expect(page.get_by_role('link',name='Ingresar a videollamada')).to_have_attribute('href','https://meet.google.com/xyz-abcd-efg')
  page.get_by_role('button',name='Cancelar turno').click()
  expect(page.get_by_text('Cancelado',exact=True)).to_be_visible()
  expect(page.get_by_role('link',name='Ingresar a videollamada')).to_have_count(0)
  page.set_viewport_size({'width':1440,'height':900})
  page.get_by_role('navigation').get_by_role('button',name='Mis mascotas').click()
  page.get_by_role('button',name='Editar').click();page.get_by_label('Nombre',exact=True).fill('Luna QA');page.get_by_role('button',name='Guardar mascota').click()
  expect(page.get_by_role('heading',name='Luna QA')).to_be_visible()
  page.reload();page.get_by_role('navigation').get_by_role('button',name='Mis mascotas').click()
  expect(page.get_by_role('heading',name='Luna QA')).to_be_visible()
  page.set_viewport_size({'width':390,'height':844})
  assert page.evaluate('document.documentElement.scrollWidth <= window.innerWidth'), page.evaluate('''() => [...document.querySelectorAll('body *')].filter(e => e.getBoundingClientRect().right > innerWidth + 1 && getComputedStyle(e).position !== 'fixed').slice(0,15).map(e => ({tag:e.tagName,cls:e.className,w:e.getBoundingClientRect().width,right:e.getBoundingClientRect().right}))''')
  expect(page.get_by_role('button',name='Desvincular')).to_have_count(0)
  page.get_by_role('button',name='Archivar').click();expect(page.get_by_text('Todavía no hay mascotas cargadas')).to_be_visible()
  assert not errors,errors
  assert ('PUT',f'/api/pets/{PET_ID}/clinics/{CID}') not in calls and ('DELETE',f'/api/pets/{PET_ID}') in calls
  print('PASS: M05/M06/M07 and M08 manual Meet, link privacy, consultation history and mobile (mock API).')
  browser.close()
finally: srv.shutdown()
