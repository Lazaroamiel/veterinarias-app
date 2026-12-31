"""Run against ONLY the disposable CI PostgreSQL container (never production)."""
import os, subprocess, uuid, threading
from concurrent.futures import ThreadPoolExecutor
container=os.environ['PG_CONTAINER']
def sql(body, checked=True):
    res=subprocess.run(['docker','exec','-i',container,'psql','-U','postgres','-d','veterinarias_ci','-v','ON_ERROR_STOP=1','-qAt'],input='\\set VERBOSITY verbose\n'+body,text=True,capture_output=True,timeout=20)
    if checked and res.returncode:raise AssertionError(res.stderr)
    return res
def uid():return str(uuid.uuid4())
a,b,v,w,c1,c2,p1,p2,p3,p4,s1,s2,s3=[uid() for _ in range(13)]
def actor(who):return f"select set_config('request.jwt.claim.sub','{who}',true);"
users=','.join(f"('{x}') " for x in (a,b,v,w))
sql(f"""
insert into auth.users(id,aud,role,email,email_confirmed_at,raw_app_meta_data,raw_user_meta_data,created_at,updated_at)
select id::uuid,'authenticated','authenticated',id||'@example.invalid',now(),'{{}}'::jsonb,'{{}}'::jsonb,now(),now() from (values {users}) u(id);
insert into public.profiles(id,full_name) select id::uuid,'QA' from (values {users}) u(id) on conflict do nothing;
insert into public.clinics(id,name,address,phone) values('{c1}','Race A','QA','123'),('{c2}','Race B','QA','123');
insert into public.clinic_memberships(clinic_id,user_id,role) values
('{c1}','{a}','client'),('{c1}','{b}','client'),('{c2}','{a}','client'),('{c1}','{v}','veterinarian'),('{c2}','{v}','veterinarian'),('{c2}','{w}','owner');
insert into public.pets(id,owner_id,clinic_id,name,species,age,age_unit,preexisting_conditions) values
('{p1}','{a}','{c1}','Luna','Perro',3,'years',false),('{p2}','{b}','{c1}','Sol','Gato',3,'years',false),('{p3}','{a}','{c1}','Toby','Perro',3,'years',false),('{p4}','{a}','{c2}','Toby','Perro',3,'years',false);
insert into public.clinic_pets(clinic_id,pet_id,owner_id) values
('{c1}','{p1}','{a}'),('{c1}','{p2}','{b}'),('{c1}','{p3}','{a}'),('{c2}','{p4}','{a}');
insert into public.appointment_slots(id,clinic_id,provider_id,provider_name,starts_at,ends_at,modality,created_by)
values ('{s1}','{c1}','{v}','QA',date_trunc('hour',now())+interval '2 days',date_trunc('hour',now())+interval '2 days 30 minutes','virtual','{v}'),
('{s2}','{c1}','{v}','QA',date_trunc('hour',now())+interval '3 days',date_trunc('hour',now())+interval '3 days 30 minutes','virtual','{v}'),
('{s3}','{c2}','{w}','QA',date_trunc('hour',now())+interval '3 days',date_trunc('hour',now())+interval '3 days 30 minutes','virtual','{w}');
""")
def race(first,second):
    barrier=threading.Barrier(2)
    def run(stmt):
        barrier.wait()
        return sql("begin;"+stmt+";select pg_sleep(0.7);commit;",False)
    with ThreadPoolExecutor(max_workers=2) as ex:
        futures=[ex.submit(run,s) for s in (first,second)]
        results=[f.result() for f in futures]
    assert sum(r.returncode==0 for r in results)==1,[(r.returncode,r.stderr) for r in results]
    assert all(r.returncode==0 or 'PT409' in r.stderr for r in results),[r.stderr for r in results]
race(actor(a)+f"select public.m07_reserve('{c1}','{s1}','{p1}')",actor(b)+f"select public.m07_reserve('{c1}','{s1}','{p2}')")
assert sql(f"select count(*) from public.appointments where slot_id='{s1}'").stdout.strip()=='1'
# Separate clinical identities do not disclose the other clinic's booking.
assert sql("begin;"+actor(a)+f"select public.m07_reserve('{c1}','{s2}','{p3}');commit;").returncode==0
assert sql("begin;"+actor(a)+f"select public.m07_reserve('{c2}','{s3}','{p4}');commit;").returncode==0
assert sql(f"select count(*) from public.appointments where pet_id in ('{p3}','{p4}')").stdout.strip()=='2'
race(actor(v)+f"select public.m07_publish('{c1}','{v}',date_trunc('hour',now())+interval '4 days',30,1,'virtual')",actor(v)+f"select public.m07_publish('{c2}','{v}',date_trunc('hour',now())+interval '4 days',30,1,'virtual')")
assert sql(f"select count(*) from public.appointment_slots where provider_id='{v}' and starts_at=date_trunc('hour',now())+interval '4 days'").stdout.strip()=='1'
print('PASS M07 concurrent transactions: one winner for the same slot and provider, independent clinic pet records')
