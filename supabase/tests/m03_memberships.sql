-- Run against a fully migrated Supabase database; all fixtures are rolled back.
begin;
do $$
declare
  sid uuid := gen_random_uuid(); own uuid := gen_random_uuid(); mgr uuid := gen_random_uuid();
  vet uuid := gen_random_uuid(); vet2 uuid := gen_random_uuid(); rec uuid := gen_random_uuid();
  cli uuid := gen_random_uuid(); unverified uuid := gen_random_uuid(); legacy uuid := gen_random_uuid();
  cid uuid; second_cid uuid; invite_id uuid; other_invite uuid; expired_invite uuid;
  host text := 'qa-'||replace(gen_random_uuid()::text,'-','')||'.example.invalid';
  result jsonb;
begin
  if has_function_privilege('anon','public.m03_invites(text,uuid,text,text,uuid)','EXECUTE') or
    has_function_privilege('authenticated','public.m03_can_manage(uuid,uuid,text)','EXECUTE') or
    has_function_privilege('authenticated','public.m03_actor()','EXECUTE') or
    has_table_privilege('authenticated','public.clinic_invitations','SELECT') or
    has_table_privilege('authenticated','public.clinic_memberships','INSERT') then raise exception 'Unsafe grants'; end if;

  insert into auth.users(id,aud,role,email,email_confirmed_at,raw_app_meta_data,raw_user_meta_data,created_at,updated_at)
    select x,'authenticated','authenticated',x::text||'@example.invalid',case when x=unverified then null else now() end,
      case when x=sid then '{"role":"superadmin"}'::jsonb when x=legacy then '{"role":"admin"}'::jsonb else '{}'::jsonb end,
      '{"role":"superadmin"}'::jsonb,now(),now()
    from unnest(array[sid,own,mgr,vet,vet2,rec,cli,unverified,legacy]) x;
  insert into public.profiles(id) values(legacy) on conflict do nothing;
  insert into public.clinics(name,address,phone) values('M03 QA A','QA','123') returning id into cid;
  insert into public.clinics(name,address,phone) values('M03 QA B','QA','456') returning id into second_cid;
  insert into public.clinic_memberships(clinic_id,user_id) values(cid,legacy);
  insert into public.clinic_domains(hostname,clinic_id,status,verified_at) values(host,cid,'active',now());

  perform set_config('request.jwt.claim.sub',sid::text,true);
  result := public.m03_invites('create',cid,upper(own::text||'@example.invalid'),'owner');
  invite_id := (result->>'id')::uuid;
  if result->>'status' is distinct from 'pending' then raise exception 'Invite not pending'; end if;
  begin perform public.m03_invites('create',cid,own::text||'@example.invalid','owner'); raise exception 'Duplicate pending invite'; exception when sqlstate 'PT409' then null; end;

  perform set_config('request.jwt.claim.sub',cli::text,true);
  if public.m03_invites('accept',null,null,null,invite_id) is not null then raise exception 'Wrong email accepted'; end if;
  if jsonb_array_length(public.m03_account_context()->'invitations')<>0 then raise exception 'Other invite visible'; end if;
  begin perform public.m03_invites('create',cid,cli::text||'@example.invalid','owner'); raise exception 'Forged role accepted'; exception when insufficient_privilege then null; end;
  result := public.m03_join_clinic(host);
  if result->>'role' is distinct from 'client' then raise exception 'Enrollment failed'; end if;
  if public.m03_join_clinic('missing.'||host) is not null then raise exception 'Unknown host enrollment'; end if;
  begin perform public.m03_team('list',cid); raise exception 'Client saw team'; exception when insufficient_privilege then null; end;

  perform set_config('request.jwt.claim.sub',unverified::text,true);
  begin perform public.m03_account_context(); raise exception 'Unverified account accepted'; exception when insufficient_privilege then null; end;
  begin perform public.m03_join_clinic(host); raise exception 'Unverified client accepted'; exception when insufficient_privilege then null; end;

  perform set_config('request.jwt.claim.sub',own::text,true);
  result := public.m03_account_context();
  if result->>'globalRole' is distinct from 'user' or jsonb_array_length(result->'invitations')<>1
    or jsonb_array_length(result->'memberships')<>0 then raise exception 'Account context incorrect'; end if;
  result := public.m03_invites('accept',null,null,null,invite_id);
  if result->>'role' is distinct from 'owner' or public.m03_invites('accept',null,null,null,invite_id) is distinct from result then
    raise exception 'Owner acceptance/retry failed'; end if;
  if public.m03_join_clinic(host)->>'role' is distinct from 'owner' then raise exception 'Enrollment downgrades owner'; end if;
  begin perform public.m03_invites('create',cid,vet2::text||'@example.invalid','owner'); raise exception 'Owner assigned owner'; exception when insufficient_privilege then null; end;
  begin perform public.m03_invites('create',second_cid,vet::text||'@example.invalid','veterinarian'); raise exception 'Cross clinic invitation'; exception when insufficient_privilege then null; end;
  invite_id := (public.m03_invites('create',cid,mgr::text||'@example.invalid','manager')->>'id')::uuid;
  other_invite := (public.m03_invites('create',cid,vet::text||'@example.invalid','veterinarian')->>'id')::uuid;
  expired_invite := (public.m03_invites('create',cid,vet2::text||'@example.invalid','veterinarian')->>'id')::uuid;
  update public.clinic_invitations set expires_at=now()-interval '1 second' where id=expired_invite;

  perform set_config('request.jwt.claim.sub',vet2::text,true);
  begin perform public.m03_invites('accept',null,null,null,expired_invite); raise exception 'Expired invitation accepted'; exception when sqlstate 'PT409' then null; end;
  perform set_config('request.jwt.claim.sub',mgr::text,true);
  perform public.m03_invites('accept',null,null,null,invite_id);
  begin perform public.m03_invites('create',cid,vet2::text||'@example.invalid','veterinarian'); raise exception 'Manager assigned vet'; exception when insufficient_privilege then null; end;
  invite_id := (public.m03_invites('create',cid,rec::text||'@example.invalid','receptionist')->>'id')::uuid;

  perform set_config('request.jwt.claim.sub',vet::text,true);
  perform public.m03_invites('accept',null,null,null,other_invite);
  begin perform public.m03_invites('create',cid,vet::text||'@example.invalid','receptionist'); raise exception 'Vet assigned staff'; exception when insufficient_privilege then null; end;

  perform set_config('request.jwt.claim.sub',sid::text,true);
  other_invite := (public.m03_invites('create',second_cid,vet::text||'@example.invalid','owner')->>'id')::uuid;
  -- Legacy M02 still returns one row per clinic despite multiple memberships.
  result := public.m02_clinics('list');
  if (select count(*) from jsonb_array_elements(result) q where q->>'id'=cid::text)<>1 then raise exception 'Duplicate clinic in legacy projection'; end if;
  perform set_config('request.jwt.claim.sub',vet::text,true);
  perform public.m03_invites('accept',null,null,null,other_invite);
  result := public.m03_account_context();
  if jsonb_array_length(result->'memberships')<>2 then raise exception 'Multi-clinic memberships failed'; end if;
  if not (result->'memberships' @> jsonb_build_array(jsonb_build_object('clinicId',cid,'role','veterinarian'))
    and result->'memberships' @> jsonb_build_array(jsonb_build_object('clinicId',second_cid,'role','owner'))) then
    raise exception 'Different roles per clinic failed';
  end if;

  perform set_config('request.jwt.claim.sub',own::text,true);
  result := public.m03_team('list',cid);
  if jsonb_array_length(result)<>4 or exists(select 1 from jsonb_array_elements(result) q where q->>'role'='client') then raise exception 'Team scope failed'; end if;
  perform public.m03_team('revoke',cid,mgr);
  perform set_config('request.jwt.claim.sub',rec::text,true);
  begin perform public.m03_invites('accept',null,null,null,invite_id); raise exception 'Revoked inviter accepted'; exception when sqlstate 'PT409' then null; end;
  perform set_config('request.jwt.claim.sub',mgr::text,true);
  begin perform public.m03_team('list',cid); raise exception 'Revoked manager read'; exception when insufficient_privilege then null; end;
  begin perform public.m03_join_clinic(host); raise exception 'Disabled member rejoined'; exception when insufficient_privilege then null; end;

  perform set_config('request.jwt.claim.sub',legacy::text,true);
  result := public.m02_clinics('list');
  if jsonb_array_length(result)<>1 or result->0->>'id' is distinct from cid::text then raise exception 'Legacy operator regression'; end if;
  begin perform public.m03_invites('create',cid,rec::text||'@example.invalid','receptionist'); raise exception 'Legacy operator invite'; exception when insufficient_privilege then null; end;
  perform set_config('request.jwt.claim.sub',sid::text,true);
  begin perform public.m02_clinics('archive',cid); raise exception 'Clinic with memberships archived'; exception when sqlstate 'PT409' then null; end;
  update auth.users set raw_app_meta_data='{}' where id=sid;
  begin perform public.m03_invites('create',cid,rec::text||'@example.invalid','owner'); raise exception 'Revoked superadmin retains permission'; exception when insufficient_privilege then null; end;
end;
$$;
rollback;
select 'PASS: verified email, multi-clinic roles, invitations, scope, revocation, client join, legacy M02; QA rolled back' as result;
