-- Tests use synthetic users and roll back all changes.
begin;
do $$
declare
  sid uuid := gen_random_uuid(); oid uuid := gen_random_uuid(); other uuid := gen_random_uuid();
  unverified uuid := gen_random_uuid(); cid uuid; rid uuid := gen_random_uuid();
  host text := 'qa-'||replace(rid::text,'-','')||'.example.invalid';
  owner_email text := oid::text||'@example.invalid'; clinic jsonb;
  result jsonb; invitation uuid; before_count bigint; other_id uuid;
begin
  if has_function_privilege('anon','public.m04_platform_overview(uuid,text,text,integer,integer)','EXECUTE')
    or not has_function_privilege('authenticated','public.m04_platform_overview(uuid,text,text,integer,integer)','EXECUTE')
    or has_function_privilege('authenticated','public.m04_snapshot(uuid,boolean)','EXECUTE')
    or has_table_privilege('authenticated','public.platform_clinic_events','SELECT')
    or has_table_privilege('authenticated','public.platform_provision_requests','INSERT') then
    raise exception 'Platform grants invalid'; end if;
  insert into auth.users(id,aud,role,email,email_confirmed_at,raw_app_meta_data,raw_user_meta_data,created_at,updated_at)
  values (sid,'authenticated','authenticated',sid::text||'@example.invalid',now(),'{"role":"superadmin"}','{}',now(),now()),
    (oid,'authenticated','authenticated',owner_email,now(),'{}','{"role":"superadmin"}',now(),now()),
    (other,'authenticated','authenticated',other::text||'@example.invalid',now(),'{}','{}',now(),now()),
    (unverified,'authenticated','authenticated',unverified::text||'@example.invalid',null,'{"role":"superadmin"}','{}',now(),now());
  insert into public.profiles(id) values(sid),(oid),(other),(unverified) on conflict do nothing;
  clinic := jsonb_build_object('name','M04 QA '||rid::text,'address','QA street','phone','123','depositAmount',500);
  perform set_config('request.jwt.claim.sub',unverified::text,true);
  begin perform public.m04_platform_overview(); raise exception 'Unverified allowed'; exception when insufficient_privilege then null; end;
  perform set_config('request.jwt.claim.sub',oid::text,true);
  begin perform public.m04_provision_clinic(rid,clinic,owner_email,host); raise exception 'Forged role allowed'; exception when insufficient_privilege then null; end;
  perform set_config('request.jwt.claim.sub',sid::text,true);
  result := public.m04_provision_clinic(rid,clinic,owner_email,host,'{"displayName":"QA M04","primaryColor":"#123456"}');
  cid := (result->>'id')::uuid;
  if cid is null or result->>'pendingOwnerCount' is distinct from '1' or result->>'ownerCount' is distinct from '0'
    or result->'domains'->0->>'status' is distinct from 'pending'
    or result->'branding'->>'primaryColor' is distinct from '#123456'
    or result->'events'->0->>'action' is distinct from 'provisioned'
    or public.wl_resolve_branding(host) is not null then raise exception 'Provision incomplete'; end if;
  invitation := (result->'ownerInvitations'->0->>'id')::uuid;
  select count(*) into before_count from public.clinics;
  result := public.m04_provision_clinic(rid,clinic,owner_email,host,'{"displayName":"QA M04","primaryColor":"#123456"}');
  if result->>'id' is distinct from cid::text or (select count(*) from public.clinics)<>before_count
    or jsonb_array_length(result->'events')<>1 then raise exception 'Retry is not idempotent'; end if;
  begin perform public.m04_provision_clinic(rid,clinic||'{"name":"Changed"}',owner_email,host);
    raise exception 'Different data with reused request ID allowed'; exception when sqlstate 'PT409' then null; end;
  begin perform public.m04_provision_clinic(gen_random_uuid(),clinic,owner_email,host);
    raise exception 'Duplicate host allowed'; exception when sqlstate 'PT409' then null; end;
  begin perform public.m04_provision_clinic(gen_random_uuid(),clinic,owner_email,null,'{"primaryColor":"red"}');
    raise exception 'Invalid brand allowed'; exception when invalid_parameter_value then null; end;
  if (select count(*) from public.clinics)<>before_count then raise exception 'Orphan clinic left after failure'; end if;
  result := public.m04_platform_overview(null,'active',host,1,0);
  if result->>'total' is distinct from '1' or result->'items'->0->>'id' is distinct from cid::text
    or (result->'items'->0) ? 'owners' then raise exception 'Directory wrong'; end if;
  result := public.m04_platform_overview(null,'all',rid::text,1,1);
  if result->>'total' is distinct from '1' or jsonb_array_length(result->'items')<>0 then raise exception 'Pagination wrong'; end if;
  begin perform public.m04_platform_overview(null,'unknown'); raise exception 'Invalid filter allowed'; exception when invalid_parameter_value then null; end;
  perform public.wl_manage('activateDomain',cid,host);
  if public.wl_resolve_branding(host) is null then raise exception 'Domain activation regressed'; end if;
  perform set_config('request.jwt.claim.sub',oid::text,true);
  result := public.m03_invites('accept',null,null,null,invitation);
  if result->>'role' is distinct from 'owner' then raise exception 'Owner invitation regressed'; end if;
  begin perform public.m04_platform_overview(cid); raise exception 'Clinic owner accessed platform'; exception when insufficient_privilege then null; end;
  begin perform public.m04_set_clinic_status(cid,false,'unauthorized'); raise exception 'Owner suspended clinic'; exception when insufficient_privilege then null; end;
  perform public.m03_invites('create',cid,other::text||'@example.invalid','manager');
  perform set_config('request.jwt.claim.sub',other::text,true);
  result := public.m03_join_clinic(host);
  if result->>'role' is distinct from 'client' then raise exception 'Client join regressed'; end if;
  perform set_config('request.jwt.claim.sub',sid::text,true);
  other_id := (public.m02_clinics('create',null,'Other QA','QA','123')->>'id')::uuid;
  result := public.m04_set_clinic_status(cid,false,'QA suspension');
  if result->>'isActive' is distinct from 'false' or result->>'clientCount' is distinct from '1'
    or result->'domains'->0->>'status' is distinct from 'pending'
    or not exists(select 1 from public.clinic_invitations where clinic_id=cid and role='manager' and status='revoked')
    or public.wl_resolve_branding(host) is not null or not exists(select 1 from public.clinics where id=other_id and is_active)
    then raise exception 'Suspension incomplete or crossed clinic'; end if;
  result := public.m04_set_clinic_status(cid,false,'Retry');
  if jsonb_array_length(result->'events')<>2 then raise exception 'Repeated suspension duplicated event'; end if;
  result := public.m04_platform_overview(null,'inactive',host);
  if result->>'total' is distinct from '1' then raise exception 'Inactive filter failed'; end if;
  perform set_config('request.jwt.claim.sub',oid::text,true);
  if jsonb_array_length(public.m03_account_context()->'memberships')<>0 then raise exception 'Suspended context exposed'; end if;
  perform set_config('request.jwt.claim.sub',sid::text,true);
  result := public.m04_set_clinic_status(cid,true,'QA restored');
  if result->>'isActive' is distinct from 'true' or result->>'ownerCount' is distinct from '1'
    or jsonb_array_length(result->'events')<>3 or public.wl_resolve_branding(host) is not null then raise exception 'Restore incorrect'; end if;
  perform public.wl_manage('activateDomain',cid,host);
  if public.wl_resolve_branding(host) is null then raise exception 'Re-verification failed'; end if;
  perform set_config('request.jwt.claim.sub',oid::text,true);
  if jsonb_array_length(public.m03_account_context()->'memberships')<>1 then raise exception 'Member lost during suspension'; end if;
  perform set_config('request.jwt.claim.sub',sid::text,true);
  update auth.users set raw_app_meta_data='{}' where id=sid;
  begin perform public.m04_platform_overview(); raise exception 'Revoked superadmin allowed'; exception when insufficient_privilege then null; end;
end;
$$;
rollback;
select 'PASS: platform authorization, atomic provisioning, idempotency, listing, isolation, suspension, domain verification and restore; QA rolled back' as result;
