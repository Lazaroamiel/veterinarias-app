-- M06 tests. All fixtures roll back; no real patient data or messages.
begin;
do $$
declare
  family uuid:=gen_random_uuid(); outsider uuid:=gen_random_uuid(); vet uuid:=gen_random_uuid();
  owner2 uuid:=gen_random_uuid(); reception uuid:=gen_random_uuid(); manager uuid:=gen_random_uuid();
  platform uuid:=gen_random_uuid(); unverified uuid:=gen_random_uuid();
  c1 uuid; c2 uuid; pet uuid; unlinked_pet uuid; result jsonb; item jsonb;
begin
  if has_table_privilege('authenticated','public.clinical_records','SELECT')
    or has_table_privilege('authenticated','public.clinical_records','INSERT')
    or has_table_privilege('anon','public.clinical_records','SELECT')
    or has_function_privilege('anon','public.m06_history(uuid,uuid,integer,integer)','EXECUTE')
    or has_function_privilege('anon','public.m06_record(uuid,uuid,text,date,text,text,text,date)','EXECUTE')
    or has_function_privilege('authenticated','public.m06_projection(public.clinical_records,boolean)','EXECUTE')
    then raise exception 'Unsafe grants'; end if;
  insert into auth.users(id,aud,role,email,email_confirmed_at,raw_app_meta_data,raw_user_meta_data,created_at,updated_at)
    select x,'authenticated','authenticated',x::text||'@example.invalid',case when x=unverified then null else now() end,
    case when x=platform then '{"role":"superadmin"}'::jsonb else '{}'::jsonb end,'{}'::jsonb,now(),now()
    from unnest(array[family,outsider,vet,owner2,reception,manager,platform,unverified]) x;
  insert into public.profiles(id,full_name) values(family,'Familia QA'),(vet,'Profesional QA'),(owner2,'Responsable QA'),(reception,'Recepción QA'),(manager,'Gerencia QA'),(unverified,'Sin verificar QA') on conflict do nothing;
  insert into public.clinics(name,address,phone) values('M06 QA A','QA','123') returning id into c1;
  insert into public.clinics(name,address,phone) values('M06 QA B','QA','456') returning id into c2;
  insert into public.clinic_memberships(clinic_id,user_id,role) values(c1,family,'client'),(c2,family,'client'),
    (c1,vet,'veterinarian'),(c2,owner2,'owner'),(c1,reception,'receptionist'),(c1,manager,'manager'),(c1,unverified,'veterinarian');
  perform set_config('request.jwt.claim.sub',family::text,true);
  pet:=(public.m05_pets('create',null,'Luna','Perro',null,3,'years',false)->>'id')::uuid;
  unlinked_pet:=(public.m05_pets('create',null,'Sol','Gato',null,3,'years',false)->>'id')::uuid;
  perform public.m05_pets('link',pet,p_clinic_id=>c1);
  perform public.m05_pets('link',pet,p_clinic_id=>c2);
  if public.m06_history(pet)->>'total' is distinct from '0' then raise exception 'Expected empty history'; end if;
  begin perform public.m06_record(c1,pet,'consultation',current_date,'QA','QA'); raise exception 'Family write bypass'; exception when insufficient_privilege then null; end;
  perform set_config('request.jwt.claim.sub',unverified::text,true);
  begin perform public.m06_record(c1,pet,'consultation',current_date,'QA','QA'); raise exception 'Unverified write'; exception when insufficient_privilege then null; end;
  perform set_config('request.jwt.claim.sub',vet::text,true);
  begin perform public.m06_record(c2,pet,'consultation',current_date,'QA','QA'); raise exception 'Cross tenant write'; exception when insufficient_privilege then null; end;
  begin perform public.m06_history(pet,c2); raise exception 'Cross tenant read'; exception when insufficient_privilege then null; end;
  if public.m06_record(c1,unlinked_pet,'consultation',current_date,'QA','QA') is not null or public.m06_history(unlinked_pet,c1) is not null
    then raise exception 'Unlinked pet visible'; end if;
  begin perform public.m06_record(c1,pet,'unknown',current_date,'QA','QA'); raise exception 'Invalid kind'; exception when invalid_parameter_value then null; end;
  begin perform public.m06_record(c1,pet,'consultation',current_date+1,'QA','QA'); raise exception 'Future attention'; exception when invalid_parameter_value then null; end;
  begin perform public.m06_record(c1,pet,'consultation',current_date,'QA',' '); raise exception 'Empty public summary'; exception when invalid_parameter_value then null; end;
  begin perform public.m06_record(c1,pet,'vaccination',current_date,'QA','QA',null,current_date-1); raise exception 'Past follow-up'; exception when invalid_parameter_value then null; end;
  result:=public.m06_record(c1,pet,'vaccination',current_date,'Vacuna QA','Resumen A','Interno A',current_date+30);
  if result->>'authorId' is distinct from vet::text or result->>'clinicId' is distinct from c1::text
    or result->>'internalNote' is distinct from 'Interno A' or result->>'kind' is distinct from 'vaccination' then raise exception 'Record projection'; end if;
  perform public.m06_record(c1,pet,'correction',current_date,'Aclaración QA','Aclaración familia','Aclaración interna');
  if public.m06_history(pet,c1)->>'total' is distinct from '2' or jsonb_array_length(public.m06_history(pet,c1,1)->'items')<>1 then raise exception 'Pagination or append failed'; end if;
  if public.m06_history(pet) is not null then raise exception 'Staff reads family endpoint'; end if;

  perform set_config('request.jwt.claim.sub',owner2::text,true);
  if public.m06_history(pet,c2)->>'total' is distinct from '0' then raise exception 'Other clinic entry leaked'; end if;
  perform public.m06_record(c2,pet,'treatment',current_date,'Tratamiento QA','Resumen B','Interno B');
  if public.m06_history(pet,c2)->>'total' is distinct from '1' then raise exception 'Clinic B projection'; end if;
  perform set_config('request.jwt.claim.sub',family::text,true);
  result:=public.m06_history(pet);
  if result->>'total' is distinct from '3' then raise exception 'Family missing records'; end if;
  for item in select * from jsonb_array_elements(result->'items') loop
    if item?'internalNote' or item?'authorId' or not item?'familySummary' then raise exception 'Private fields leaked'; end if;
  end loop;
  if result::text like '%Interno A%' or result::text like '%Interno B%' then raise exception 'Private text leaked'; end if;
  perform set_config('request.jwt.claim.sub',outsider::text,true);
  if public.m06_history(pet) is not null then raise exception 'Other household read'; end if;
  perform set_config('request.jwt.claim.sub',reception::text,true);
  begin perform public.m06_history(pet,c1); raise exception 'Reception read'; exception when insufficient_privilege then null; end;
  begin perform public.m06_record(c1,pet,'consultation',current_date,'QA','QA'); raise exception 'Reception write'; exception when insufficient_privilege then null; end;
  perform set_config('request.jwt.claim.sub',manager::text,true);
  begin perform public.m06_history(pet,c1); raise exception 'Manager read'; exception when insufficient_privilege then null; end;
  perform set_config('request.jwt.claim.sub',platform::text,true);
  begin perform public.m06_history(pet,c1); raise exception 'Platform read'; exception when insufficient_privilege then null; end;
  perform set_config('request.jwt.claim.sub',family::text,true);
  perform public.m05_pets('unlink',pet,p_clinic_id=>c1);
  if public.m06_history(pet)->>'total' is distinct from '3' then raise exception 'Family history lost after unlink'; end if;
  perform set_config('request.jwt.claim.sub',vet::text,true);
  if public.m06_history(pet,c1) is not null or public.m06_record(c1,pet,'consultation',current_date,'QA','QA') is not null
    then raise exception 'Revoked patient still available'; end if;
  perform set_config('request.jwt.claim.sub',owner2::text,true);
  update public.clinics set is_active=false where id=c2;
  begin perform public.m06_history(pet,c2); raise exception 'Suspended clinic read'; exception when insufficient_privilege then null; end;
  begin perform public.m06_record(c2,pet,'consultation',current_date,'QA','QA'); raise exception 'Suspended clinic write'; exception when insufficient_privilege then null; end;
  perform set_config('request.jwt.claim.sub',family::text,true);
  if public.m06_history(pet)->>'total' is distinct from '3' then raise exception 'Family history lost during suspension'; end if;
  perform public.m05_pets('link',pet,p_clinic_id=>c1);
  update public.clinic_memberships set is_active=false where clinic_id=c1 and user_id=vet;
  perform set_config('request.jwt.claim.sub',vet::text,true);
  begin perform public.m06_history(pet,c1); raise exception 'Revoked staff read'; exception when insufficient_privilege then null; end;
  begin perform public.m06_record(c1,pet,'consultation',current_date,'QA','QA'); raise exception 'Revoked staff write'; exception when insufficient_privilege then null; end;
  perform set_config('request.jwt.claim.sub',family::text,true);
  perform public.m05_pets('archive',pet);
  if public.m06_history(pet) is not null or (select count(*) from public.clinical_records where pet_id=pet)<>3 then raise exception 'Archive must hide but preserve history'; end if;
end $$;
rollback;
select 'PASS M06: append-only history, attributable authors, family projections, isolation, permission revocation, archival' as result;
