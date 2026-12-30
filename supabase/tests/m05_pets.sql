-- M05 integration checks; never persist test accounts, pets or memberships.
begin;
do $$
declare
  family uuid:=gen_random_uuid(); other_family uuid:=gen_random_uuid(); vet uuid:=gen_random_uuid();
  other_vet uuid:=gen_random_uuid(); rec uuid:=gen_random_uuid(); platform uuid:=gen_random_uuid();
  unverified uuid:=gen_random_uuid(); c1 uuid; c2 uuid; pet uuid; other_pet uuid;
  result jsonb;
begin
  if has_table_privilege('authenticated','public.pets','SELECT') or has_table_privilege('authenticated','public.clinic_pets','INSERT')
    or has_function_privilege('anon','public.m05_pets(text,uuid,text,text,text,integer,text,boolean,uuid,integer,integer)','EXECUTE')
    or has_function_privilege('authenticated','public.m05_family_pet(public.pets)','EXECUTE') then raise exception 'Unsafe grants'; end if;
  insert into auth.users(id,aud,role,email,email_confirmed_at,raw_app_meta_data,raw_user_meta_data,created_at,updated_at)
    select x,'authenticated','authenticated',x::text||'@example.invalid',case when x=unverified then null else now() end,
    case when x=platform then '{"role":"superadmin"}'::jsonb else '{}'::jsonb end,'{"role":"superadmin"}'::jsonb,now(),now()
    from unnest(array[family,other_family,vet,other_vet,rec,platform,unverified]) x;
  insert into public.profiles(id,full_name) values(family,'Familia QA'),(other_family,'Otra familia'),(vet,'Vet A'),(other_vet,'Vet B'),(rec,'Recepción') on conflict do nothing;
  insert into public.clinics(name,address,phone) values('M05 QA A','QA','123') returning id into c1;
  insert into public.clinics(name,address,phone) values('M05 QA B','QA','456') returning id into c2;
  insert into public.clinic_memberships(clinic_id,user_id,role) values(c1,family,'client'),(c2,family,'client'),
    (c1,other_family,'client'),(c1,vet,'veterinarian'),(c2,other_vet,'owner'),(c1,rec,'receptionist');

  perform set_config('request.jwt.claim.sub',unverified::text,true);
  begin perform public.m05_pets('create',null,'N','Perro',null,3,'years',false); raise exception 'Unverified create'; exception when insufficient_privilege then null; end;
  perform set_config('request.jwt.claim.sub',family::text,true);
  begin perform public.m05_pets('create',null,' ','Perro',null,3,'years',false); raise exception 'Invalid name'; exception when invalid_parameter_value then null; end;
  begin perform public.m05_pets('create',null,'N','Perro',null,101,'years',false); raise exception 'Invalid age'; exception when invalid_parameter_value then null; end;
  begin perform public.m05_pets('create',null,'N','Perro',null,3,'years',null); raise exception 'Missing health flag'; exception when invalid_parameter_value then null; end;
  result:=public.m05_pets('create',null,' Luna ','Perro','Mestiza',4,'years',true);
  pet:=(result->>'id')::uuid;
  if result->>'name' is distinct from 'Luna' or jsonb_array_length(result->'clinics')<>0 then raise exception 'Create failed'; end if;
  result:=public.m05_pets('list');
  if result->>'total' is distinct from '1' or result->'items'->0->>'id' is distinct from pet::text then raise exception 'Own listing failed'; end if;
  result:=public.m05_pets('update',pet,'Luna','Perro',null,48,'months',true);
  if result->>'ageUnit' is distinct from 'months' then raise exception 'Update failed'; end if;

  perform set_config('request.jwt.claim.sub',other_family::text,true);
  if public.m05_pets('list')->>'total' is distinct from '0' or public.m05_pets('get',pet) is not null
    or public.m05_pets('update',pet,'Robo','Perro',null,2,'years',false) is not null
    or public.m05_pets('archive',pet) is not null or public.m05_pets('link',pet,p_clinic_id=>c1) is not null
    then raise exception 'Ownership bypass'; end if;
  other_pet:=(public.m05_pets('create',null,'Sol','Gato',null,2,'years',false)->>'id')::uuid;
  begin perform public.m05_pets('link',other_pet,p_clinic_id=>c2); raise exception 'Link without membership'; exception when insufficient_privilege then null; end;
  perform public.m05_pets('link',other_pet,p_clinic_id=>c1);

  perform set_config('request.jwt.claim.sub',vet::text,true);
  if public.m05_patients(c1,pet) is not null or public.m05_patients(c1)->>'total' is distinct from '1' then raise exception 'Unshared pet visible'; end if;
  begin perform public.m05_patients(c2); raise exception 'Cross clinic read'; exception when insufficient_privilege then null; end;

  perform set_config('request.jwt.claim.sub',family::text,true);
  result:=public.m05_pets('link',pet,p_clinic_id=>c1);
  perform public.m05_pets('link',pet,p_clinic_id=>c1);
  if jsonb_array_length(result->'clinics')<>1 then raise exception 'Link failed'; end if;
  begin perform public.m05_patients(c1); raise exception 'Client reads patients'; exception when insufficient_privilege then null; end;

  perform set_config('request.jwt.claim.sub',vet::text,true);
  result:=public.m05_patients(c1,pet);
  if result->>'preexistingConditions' is distinct from 'true' or result?'clinics' or result->'owner'->>'id' is distinct from family::text
    or public.m05_patients(c1,p_query=>'Luna')->>'total' is distinct from '1' then raise exception 'Staff projection failed'; end if;
  if public.m05_pets('get',pet) is not null then raise exception 'Staff reads private family endpoint'; end if;
  perform set_config('request.jwt.claim.sub',rec::text,true);
  if public.m05_patients(c1,pet)->'preexistingConditions' is distinct from 'null'::jsonb then raise exception 'Reception health flag'; end if;
  perform set_config('request.jwt.claim.sub',other_vet::text,true);
  if public.m05_patients(c2,pet) is not null then raise exception 'Cross clinic patient visible'; end if;
  perform set_config('request.jwt.claim.sub',platform::text,true);
  begin perform public.m05_patients(c1); raise exception 'Platform clinical access'; exception when insufficient_privilege then null; end;

  perform set_config('request.jwt.claim.sub',family::text,true);
  perform public.m05_pets('link',pet,p_clinic_id=>c2);
  perform public.m05_pets('unlink',pet,p_clinic_id=>c1);
  perform set_config('request.jwt.claim.sub',vet::text,true);
  if public.m05_patients(c1,pet) is not null then raise exception 'Unlink did not revoke'; end if;
  perform set_config('request.jwt.claim.sub',other_vet::text,true);
  if public.m05_patients(c2,pet)->>'id' is distinct from pet::text then raise exception 'Unlink affected other clinic'; end if;
  update public.clinic_memberships set is_active=false where clinic_id=c2 and user_id=family;
  if public.m05_patients(c2,pet) is not null then raise exception 'Disabled client visible'; end if;
  update public.clinic_memberships set is_active=true where clinic_id=c2 and user_id=family;
  update public.clinics set is_active=false where id=c2;
  begin perform public.m05_patients(c2); raise exception 'Suspended clinic visible'; exception when insufficient_privilege then null; end;
  perform set_config('request.jwt.claim.sub',family::text,true);
  perform public.m05_pets('unlink',pet,p_clinic_id=>c2);
  if jsonb_array_length(public.m05_pets('get',pet)->'clinics')<>0 then raise exception 'Unlink during suspension failed'; end if;
  perform public.m05_pets('link',pet,p_clinic_id=>c1);
  perform public.m05_pets('archive',pet);
  if public.m05_pets('get',pet) is not null or public.m05_pets('list')->>'total' is distinct from '0' then raise exception 'Archive still visible'; end if;
  perform set_config('request.jwt.claim.sub',vet::text,true);
  if public.m05_patients(c1,pet) is not null then raise exception 'Archived pet visible to vet'; end if;
  update public.clinic_memberships set is_active=false where clinic_id=c1 and user_id=vet;
  begin perform public.m05_patients(c1); raise exception 'Revoked staff visible'; exception when insufficient_privilege then null; end;
end $$;
rollback;
select 'PASS M05: pet ownership, verified accounts, explicit sharing, scope, privacy, suspension, revocation, archival' as result;
