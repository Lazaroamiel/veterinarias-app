-- Distinct free portal links, scope checks and custom domain compatibility.
begin;
do $$
declare
  family uuid:=gen_random_uuid(); vet uuid:=gen_random_uuid();
  c1 uuid; c2 uuid; s1 text; s2 text; p1 uuid; p2 uuid; r jsonb;
  domain_a text:='portal-'||gen_random_uuid()::text||'.example.invalid';
begin
  insert into auth.users(id,aud,role,email,email_confirmed_at,raw_app_meta_data,raw_user_meta_data,created_at,updated_at)
    select x,'authenticated','authenticated',x::text||'@example.invalid',now(),'{}'::jsonb,'{}'::jsonb,now(),now()
    from unnest(array[family,vet]) x;
  insert into public.profiles(id,full_name) values(family,'Global name'),(vet,'QA Vet') on conflict do nothing;
  insert into public.clinics(name,address,phone) values('La Vet del Parque','QA','123') returning id,portal_slug into c1,s1;
  insert into public.clinics(name,address,phone) values('La Vet del Parque','QA','456') returning id,portal_slug into c2,s2;
  if s1=s2 or s1 not like 'la-vet-del-parque-%' or s2 not like 'la-vet-del-parque-%' then raise exception 'Portal identifiers not unique/readable'; end if;
  if public.m10_portal_branding(s1)->>'clinicId' is distinct from c1::text
    or public.m10_portal_branding(s2)->>'clinicId' is distinct from c2::text
    or public.m10_portal_branding('not-a-clinic') is not null then raise exception 'Portal branding resolution'; end if;
  if public.m04_snapshot(c1,true)->>'portalSlug' is distinct from s1 then raise exception 'Missing portal link in superadmin detail'; end if;
  update public.clinics set name='Renamed Vet' where id=c1;
  if (select portal_slug from public.clinics where id=c1) is distinct from s1 then raise exception 'Link changed after clinic rename'; end if;
  begin update public.clinics set portal_slug='different' where id=c1; raise exception 'Reassigned slug'; exception when invalid_parameter_value then null; end;
  insert into public.clinic_domains(hostname,clinic_id,status,verified_at) values(domain_a,c1,'active',now());
  insert into public.clinic_memberships(clinic_id,user_id,role) values(c1,vet,'owner');

  perform set_config('request.jwt.claim.sub',family::text,true);
  if public.m09_account_context('portal:'||s1)->'memberships'<>'[]'::jsonb then raise exception 'Implicit membership'; end if;
  if public.m03_join_clinic('portal:'||s1)->>'clinicId' is distinct from c1::text then raise exception 'Join A failed'; end if;
  perform public.m09_client_profile('portal:'||s1,'save','Family A','111');
  p1:=(public.m09_pets('portal:'||s1,'create',null,'Luna A','Perro',null,2,'years',false)->>'id')::uuid;
  if p1 is null then raise exception 'Create A failed'; end if;
  begin perform public.m09_pets('portal:'||s2,'list'); raise exception 'No membership guard'; exception when insufficient_privilege then null; end;
  if public.m03_join_clinic('portal:'||s2)->>'clinicId' is distinct from c2::text then raise exception 'Join B failed'; end if;
  if public.m09_client_profile('portal:'||s2,'get')->>'fullName' is not null
    or public.m09_pets('portal:'||s2,'list')->>'total' is distinct from '0'
    or public.m09_pets('portal:'||s2,'get',p1) is not null
    then raise exception 'Cross-portal customer data'; end if;
  p2:=(public.m09_pets('portal:'||s2,'create',null,'Luna B','Perro',null,3,'years',false)->>'id')::uuid;
  if p2 is null or p1=p2 or public.m09_pets(domain_a,'get',p1)->>'name' is distinct from 'Luna A'
    or public.m09_pets(domain_a,'get',p2) is not null then raise exception 'Custom domain did not retain correct clinic'; end if;
  r:=public.m09_account_context('portal:'||s2);
  if jsonb_array_length(r->'memberships')<>1 or r->'memberships'->0->>'clinicId' is distinct from c2::text then raise exception 'Cross-portal memberships'; end if;
  update public.clinics set is_active=false where id=c2;
  if public.m10_portal_branding(s2) is not null or public.m03_join_clinic('portal:'||s2) is not null then raise exception 'Suspended portal visible'; end if;
  begin perform public.m09_pets('portal:'||s2,'list'); raise exception 'Suspended portal accessible'; exception when insufficient_privilege then null; end;
  raise notice 'PASS M10: unique persistent free links, scoped registration and customer data, existing custom domains, suspension.';
end $$;
rollback;
