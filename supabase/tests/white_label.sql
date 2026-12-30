-- Transactional QA. No real users/domains/clinics are changed.
begin;
do $$
declare
  super_id uuid := gen_random_uuid();
  operator_id uuid := gen_random_uuid();
  clinic_a uuid;
  clinic_b uuid;
  host text := 'qa-' || replace(gen_random_uuid()::text,'-','') || '.example.invalid';
  result jsonb;
  mgmt text := 'public.wl_manage(text,uuid,text,text,text,text,text,text)';
  resolver text := 'public.wl_resolve_branding(text)';
begin
  if has_function_privilege('anon',mgmt,'EXECUTE') or not has_function_privilege('authenticated',mgmt,'EXECUTE')
    or not has_function_privilege('anon',resolver,'EXECUTE') or has_table_privilege('anon','public.clinic_domains','SELECT')
    or has_table_privilege('authenticated','public.clinic_branding','SELECT') then raise exception 'Incorrect grants'; end if;
  insert into auth.users(id,aud,role,email,raw_app_meta_data,raw_user_meta_data,created_at,updated_at)
    values(super_id,'authenticated','authenticated',super_id::text||'@example.invalid','{"role":"superadmin"}','{}',now(),now()),
      (operator_id,'authenticated','authenticated',operator_id::text||'@example.invalid','{"role":"admin"}','{"role":"superadmin"}',now(),now());
  insert into public.profiles(id) values(super_id),(operator_id) on conflict do nothing;
  insert into public.clinics(name,address,phone) values('WL QA A','QA','123') returning id into clinic_a;
  insert into public.clinics(name,address,phone) values('WL QA B','QA','456') returning id into clinic_b;
  perform set_config('request.jwt.claim.sub',super_id::text,true);
  result := public.wl_manage('getBranding',clinic_a);
  if result->>'displayName' is distinct from 'WL QA A' then raise exception 'Fallback failed'; end if;
  result := public.wl_manage('saveBranding',clinic_a,null,'Vet QA Alba','https://assets.example.invalid/logo.png',null,'#123456','#ABCDEF');
  if result->>'displayName' is distinct from 'Vet QA Alba' then raise exception 'Branding save failed'; end if;
  result := public.wl_manage('registerDomain',clinic_a,upper(host));
  if result->>'status' is distinct from 'pending' or public.wl_resolve_branding(host) is not null then raise exception 'Pending domain leaked'; end if;
  begin perform public.wl_manage('registerDomain',clinic_b,host); raise exception 'Cross-clinic duplicate allowed'; exception when sqlstate 'PT409' then null; end;
  begin perform public.wl_manage('registerDomain',clinic_a,'veterinarias-app.onrender.com'); raise exception 'Reserved host allowed'; exception when invalid_parameter_value then null; end;
  begin perform public.wl_manage('saveBranding',clinic_a,null,'Bad','javascript:alert(1)',null,'red',null); raise exception 'Unsafe branding allowed'; exception when invalid_parameter_value then null; end;
  result := public.wl_manage('activateDomain',clinic_a,host);
  if result->>'status' is distinct from 'active' or result->>'verifiedAt' is null then raise exception 'Activation failed'; end if;
  result := public.wl_resolve_branding(upper(host));
  if result->>'clinicId' is distinct from clinic_a::text or result->>'displayName' is distinct from 'Vet QA Alba' or result->>'primaryColor' is distinct from '#123456'
    or result ? 'phone' or result ? 'operatorId' then raise exception 'Wrong public branding'; end if;
  if public.wl_resolve_branding('unregistered.'||host) is not null then raise exception 'Wildcard match allowed'; end if;
  perform set_config('request.jwt.claim.sub',operator_id::text,true);
  begin perform public.wl_manage('saveBranding',clinic_a,null,'Forbidden'); raise exception 'Operator write allowed'; exception when insufficient_privilege then null; end;
  perform set_config('request.jwt.claim.sub',super_id::text,true);
  perform public.wl_manage('disableDomain',clinic_a,host);
  if public.wl_resolve_branding(host) is not null then raise exception 'Disabled domain leaked'; end if;
  begin perform public.wl_manage('activateDomain',clinic_a,host); raise exception 'Disabled direct activation allowed'; exception when sqlstate 'PT409' then null; end;
  perform public.wl_manage('registerDomain',clinic_a,host);
  perform public.wl_manage('activateDomain',clinic_a,host);
  update public.clinics set is_active=false where id=clinic_a;
  if public.wl_resolve_branding(host) is not null then raise exception 'Archived clinic leaked'; end if;
  update auth.users set raw_app_meta_data='{}' where id=super_id;
  begin perform public.wl_manage('listDomains',clinic_b); raise exception 'Revoked role accepted'; exception when insufficient_privilege then null; end;
end;
$$;
rollback;
select 'PASS: branding, exact host, domain lifecycle, role/tenant isolation; QA rolled back' as result;
