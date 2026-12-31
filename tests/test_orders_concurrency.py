"""M13 races in the disposable CI database only."""
import json, os, subprocess, threading, uuid
from concurrent.futures import ThreadPoolExecutor
container=os.environ['PG_CONTAINER']
def sql(body, checked=True):
    r=subprocess.run(['docker','exec','-i',container,'psql','-U','postgres','-d','veterinarias_ci','-v','ON_ERROR_STOP=1','-qAt'],input="\\set VERBOSITY verbose\n"+body,text=True,capture_output=True,timeout=30)
    if checked and r.returncode:raise AssertionError(r.stderr)
    return r
def uid():return str(uuid.uuid4())
a,b,c,p,req1,req2,req3=[uid() for _ in range(7)]
sql(f"""
insert into auth.users(id,aud,role,email,email_confirmed_at,raw_app_meta_data,raw_user_meta_data,created_at,updated_at)
select id::uuid,'authenticated','authenticated',id||'@example.invalid',now(),'{{}}'::jsonb,'{{}}'::jsonb,now(),now() from (values ('{a}'),('{b}')) u(id);
insert into public.profiles(id,full_name) values('{a}','QA'),('{b}','QA') on conflict do nothing;
insert into public.clinics(id,name,address,phone) values('{c}','Orders Race','QA','123');
insert into public.clinic_memberships(clinic_id,user_id,role) values('{c}','{a}','client'),('{c}','{b}','client');
insert into public.store_products(id,clinic_id,name,category,price_cents,stock,published) values('{p}','{c}','QA','QA',100,1,true);
""")
slug=sql(f"select portal_slug from public.clinics where id='{c}';").stdout.strip()
cart=json.dumps([{'productId':p,'quantity':1,'priceCents':100}])
def create(client,request):
    return f"select set_config('request.jwt.claim.sub','{client}',true);select public.m13_orders('portal:{slug}','{c}','create','{request}','{cart}');"
def race(first,second):
    barrier=threading.Barrier(2)
    def run(stmt):
        barrier.wait()
        return sql("begin;"+stmt+"select pg_sleep(0.5);commit;",False)
    with ThreadPoolExecutor(max_workers=2) as ex:
        futures=[ex.submit(run,s) for s in (first,second)]
        return [f.result() for f in futures]
r=race(create(a,req1),create(b,req2))
assert sum(x.returncode==0 for x in r)==1,[(x.returncode,x.stderr) for x in r]
assert all(x.returncode==0 or 'PT409' in x.stderr for x in r)
assert sql(f"select stock from public.store_products where id='{p}';").stdout.strip()=='0'
assert sql(f"select count(*) from public.store_orders where clinic_id='{c}';").stdout.strip()=='1'
sql(f"update public.store_products set stock=1 where id='{p}';")
r=race(create(a,req3),create(a,req3))
assert all(x.returncode==0 for x in r),[(x.returncode,x.stderr) for x in r]
assert sql(f"select count(*) from public.store_orders where clinic_id='{c}';").stdout.strip()=='2'
assert sql(f"select stock from public.store_products where id='{p}';").stdout.strip()=='0'
print('PASS M13 concurrent stock and identical retry: no oversell, no duplicate order')
