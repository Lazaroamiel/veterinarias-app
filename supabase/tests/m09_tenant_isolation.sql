-- One login can independently register at two clinics. No automatic data import.
begin;
do $$
declare
  family uuid:=gen_random_uuid(); vet_a uuid:=gen_random_uuid(); vet_b uuid:=gen_random_uuid();
  c1 uuid; c2 uuid; p1 uuid; p2 uuid; slot_a uuid; slot_b uuid;
  host_a text:='a-'||gen_random_uuid()::text||'.example.invalid';
  host_b text:='b-'||gen_random_uuid()::text||'.example.invalid';
  start_at timestamptz:=date_trunc('hour',now())+interval '2 days';
  r jsonb;
begin
  if has_table_privilege('authenticated','public.clinic_client_profiles','SELECT')
    or has_function_privilege('authenticated','public.m05_pets(text,uuid,text,text,text,integer,text,boolean,uuid,integer,integer)','EXECUTE')
    or has_function_privilege('authenticated','public.m06_history(uuid,uuid,integer,integer)','EXECUTE')
    or has_function_privilege('authenticated','public.m07_my_appointments(timestamptz,timestamptz)','EXECUTE')
    or has_function_privilege('authenticated','public.m03_account_context()','EXECUTE')
    or has_function_privilege('anon','public.m09_pets(text,text,uuid,text,text,text,integer,text,boolean,integer,integer)','EXECUTE')
    then raise exception 'Unsafe grants'; end if;
  insert into auth.users(id,aud,role,email,email_confirmed_at,raw_app_meta_data,raw_user_meta_data,created_at,updated_at)
    select x,'authenticated','authenticated',x::text||'@example.invalid',now(),'{}'::jsonb,'{}'::jsonb,now(),now()
    from unnest(array[family,vet_a,vet_b]) x;
  insert into public.profiles(id,full_name,phone) values(family,'Global name must not propagate','999'),(vet_a,'Vet A',null),(vet_b,'Vet B',null)
    on conflict do nothing;
  insert into public.clinics(name,address,phone) values('M09 A','QA','123') returning id into c1;
  insert into public.clinics(name,address,phone) values('M09 B','QA','456') returning id into c2;
  insert into public.clinic_domains(hostname,clinic_id,status,verified_at) values(host_a,c1,'active',now()),(host_b,c2,'active',now());
  insert into public.clinic_memberships(clinic_id,user_id,role) values(c1,vet_a,'owner'),(c2,vet_b,'owner');

  perform set_config('request.jwt.claim.sub',family::text,true);
  if public.m09_account_context(host_a)->'memberships'<>'[]'::jsonb then raise exception 'Unexpected membership'; end if;
  perform public.m03_join_clinic(host_a);
  perform public.m09_client_profile(host_a,'save','Family A','111');
  p1:=(public.m09_pets(host_a,'create',null,'Luna A','Perro',null,3,'years',false)->>'id')::uuid;
  if p1 is null or public.m09_pets(host_a,'list')->>'total' is distinct from '1' then raise exception 'Scoped pet create/list'; end if;
  begin perform public.m09_pets(host_b,'list'); raise exception 'Unregistered client accessed clinic B'; exception when insufficient_privilege then null; end;
  begin perform public.m09_pets(null,'list'); raise exception 'Central client listing'; exception when insufficient_privilege then null; end;
  perform public.m03_join_clinic(host_b);
  if public.m09_client_profile(host_b,'get')->>'fullName' is not null or public.m09_client_profile(host_b,'get')->>'phone' is not null
    then raise exception 'Contact inherited from another clinic'; end if;
  if public.m09_pets(host_b,'list')->>'total' is distinct from '0' then raise exception 'Pet auto-imported'; end if;
  perform public.m09_client_profile(host_b,'save','Family B','222');
  p2:=(public.m09_pets(host_b,'create',null,'Luna B','Perro',null,4,'years',true)->>'id')::uuid;
  if p1=p2 or public.m09_pets(host_b,'get',p1) is not null
    or public.m09_pets(host_b,'update',p1,'Stolen','Perro',null,1,'years',false) is not null
    or public.m09_pets(host_b,'archive',p1) is not null
    or public.m09_pets(host_a,'get',p1)->>'name' is distinct from 'Luna A'
    then raise exception 'Cross-tenant pet mutation'; end if;
  if public.m09_client_profile(host_a,'get')->>'phone' is distinct from '111' then raise exception 'Contact mutation leaked'; end if;
  r:=public.m09_account_context(host_a);
  if jsonb_array_length(r->'memberships')<>1 or r->'memberships'->0->>'clinicId' is distinct from c1::text
    or public.m09_account_context(null)->'memberships'<>'[]'::jsonb then raise exception 'Tenant directory leaked'; end if;
  begin perform public.m09_pets(host_a,'link',p1); raise exception 'Cross-tenant sharing action accepted'; exception when invalid_parameter_value then null; end;
  begin
    insert into public.clinic_pets(clinic_id,pet_id,owner_id) values(c2,p1,family);
    raise exception 'Tenant FK allowed sharing';
  exception when unique_violation or foreign_key_violation then null; end;

  perform set_config('request.jwt.claim.sub',vet_a::text,true);
  if public.m05_patients(c1,p1)->'owner'->>'fullName' is distinct from 'Family A'
    or public.m05_patients(c1,p2) is not null then raise exception 'Staff contact/pet scope'; end if;
  perform public.m06_record(c1,p1,'vaccination',current_date,'Vaccine A','Summary A','Private A');
  perform public.m07_publish(c1,vet_a,start_at,30,1,'virtual');
  select id into slot_a from public.appointment_slots where clinic_id=c1;
  perform set_config('request.jwt.claim.sub',vet_b::text,true);
  if public.m05_patients(c2,p2)->'owner'->>'fullName' is distinct from 'Family B'
    or public.m05_patients(c2,p1) is not null then raise exception 'Staff contact/pet scope B'; end if;
  perform public.m06_record(c2,p2,'vaccination',current_date,'Vaccine B','Summary B','Private B');
  perform public.m07_publish(c2,vet_b,start_at,30,1,'virtual');
  select id into slot_b from public.appointment_slots where clinic_id=c2;
  perform set_config('request.jwt.claim.sub',family::text,true);
  if public.m09_family_history(host_b,p1) is not null or public.m09_family_history(host_a,p2) is not null
    or public.m09_family_history(host_a,p1)->'items'->0->>'title' is distinct from 'Vaccine A'
    or public.m09_family_history(host_b,p2)->'items'->0->>'title' is distinct from 'Vaccine B'
    or public.m09_family_history(host_a,p1)->'items'->0 ? 'internalNote' then raise exception 'Clinical record leaked'; end if;
  if public.m07_reserve(c2,slot_b,p1) is not null then raise exception 'Cross-clinic pet reservation'; end if;
  perform public.m07_reserve(c1,slot_a,p1);
  perform public.m07_reserve(c2,slot_b,p2);
  r:=public.m09_my_appointments(host_a,start_at,start_at+interval '1 day');
  if jsonb_array_length(r)<>1 or r->0->>'clinicId' is distinct from c1::text then raise exception 'Cross-clinic appointments'; end if;
  r:=public.m09_my_appointments(host_b,start_at,start_at+interval '1 day');
  if jsonb_array_length(r)<>1 or r->0->>'clinicId' is distinct from c2::text then raise exception 'Cross-clinic appointments B'; end if;
  raise notice 'PASS M09: tenant host, independent contact/pets, no sharing, clinical history and appointments.';
end $$;
rollback;
