-- M08.1: scoped Calendar grant reuse and authorized appointment timestamps.
begin;
create or replace function public.m08_connection(p_clinic_id uuid,p_action text,p_sealed text default null,p_proof text default null) returns jsonb
language plpgsql security definer set search_path='' as $$
declare a record;
begin
  select * into a from public.m03_actor();
  if not found then raise exception 'Verified account required' using errcode='42501'; end if;
  if p_action not in ('status','save','disconnect','load') or p_action is null then raise exception 'Invalid action' using errcode='22023'; end if;
  if p_action='disconnect' then
    -- A revoked professional may still remove their own grant.
    delete from public.meet_connections where clinic_id=p_clinic_id and provider_id=a.id;
    return jsonb_build_object('connected',false);
  end if;
  perform 1 from public.clinics c where c.id=p_clinic_id and c.is_active for update;
  if not found or not public.m07_provider_active(p_clinic_id,a.id) then raise exception 'Active provider required' using errcode='42501'; end if;
  if p_action='load' then
    if not public.m08_backend_authorized(p_proof) then raise exception 'Backend proof required' using errcode='42501'; end if;
    return coalesce((select jsonb_build_object('connected',true,'sealedToken',sealed_token) from public.meet_connections where clinic_id=p_clinic_id and provider_id=a.id),jsonb_build_object('connected',false));
  end if;
  if p_action='save' then
    if not public.m08_backend_authorized(p_proof) then raise exception 'Backend proof required' using errcode='42501'; end if;
    if p_sealed is null or length(p_sealed) not between 40 and 8192 or p_sealed !~ '^[A-Za-z0-9_-]+$' then raise exception 'Invalid grant' using errcode='22023'; end if;
    insert into public.meet_connections(clinic_id,provider_id,sealed_token) values(p_clinic_id,a.id,p_sealed)
    on conflict(clinic_id,provider_id) do update set sealed_token=excluded.sealed_token,updated_at=now();
  end if;
  return jsonb_build_object('connected',exists(select 1 from public.meet_connections where clinic_id=p_clinic_id and provider_id=a.id));
end $$;
create or replace function public.m08_room(p_clinic_id uuid,p_appointment_id uuid,p_action text,p_claim uuid default null,p_url text default null,p_proof text default null)
returns jsonb language plpgsql security definer set search_path='' as $$
declare a record; r public.appointments%rowtype; s public.appointment_slots%rowtype; actor_role text; sealed text; grant_version timestamptz;
begin
  select * into a from public.m03_actor();
  if not found then raise exception 'Verified account required' using errcode='42501'; end if;
  if p_action is null or p_action not in ('claim','release','publish') then raise exception 'Invalid action' using errcode='22023'; end if;
  if (p_action in ('claim','release') or p_claim is not null) and not public.m08_backend_authorized(p_proof) then raise exception 'Backend proof required' using errcode='42501'; end if;
  perform 1 from public.clinics c where c.id=p_clinic_id and c.is_active for update;
  actor_role:=public.m07_role(p_clinic_id,a.id);
  if actor_role is null or actor_role='client' then raise exception 'Staff required' using errcode='42501'; end if;
  select * into r from public.appointments x where x.id=p_appointment_id and x.clinic_id=p_clinic_id for update;
  if not found then return null; end if;
  select * into s from public.appointment_slots x where x.id=r.slot_id;
  if actor_role='veterinarian' and s.provider_id<>a.id then return null; end if;
  if p_action='release' then
    if p_claim is not null and p_claim=r.meeting_claim then
      update public.appointments set meeting_claim=null,meeting_claim_until=null,meeting_grant_version=null where id=r.id;
    end if;
    return jsonb_build_object('released',true);
  end if;
  if not public.m08_room_eligible(r,s) then raise exception 'Virtual appointment not eligible' using errcode='PT409'; end if;
  if r.meeting_url is not null then
    if p_action='claim' or p_url=r.meeting_url then return public.m07_projection(r,s,true); end if;
    raise exception 'Meeting already assigned' using errcode='PT409';
  end if;
  if p_action='claim' then
    if r.meeting_claim_until>now() then raise exception 'Meeting creation already in progress' using errcode='PT409'; end if;
    select sealed_token,updated_at into sealed,grant_version from public.meet_connections where clinic_id=p_clinic_id and provider_id=s.provider_id;
    if not found then return jsonb_build_object('connected',false); end if;
    update public.appointments set meeting_claim=gen_random_uuid(),meeting_claim_until=now()+interval '2 minutes',meeting_grant_version=grant_version where id=r.id returning * into r;
    return jsonb_build_object('claim',r.meeting_claim,'providerId',s.provider_id,'sealedToken',sealed,'startsAt',s.starts_at,'endsAt',s.ends_at);
  end if;
  if p_url is null or p_url !~ '^https://meet[.]google[.]com/[a-z]{3}-[a-z]{4}-[a-z]{3}$' then raise exception 'Invalid Meet URL' using errcode='22023'; end if;
  if (p_claim is null and r.meeting_claim_until>now()) or (p_claim is not null and (r.meeting_claim is distinct from p_claim or r.meeting_claim_until is null or r.meeting_claim_until<=now()))
    then raise exception 'Invalid meeting claim' using errcode='PT409'; end if;
  if p_claim is not null and not exists(select 1 from public.meet_connections where clinic_id=p_clinic_id and provider_id=s.provider_id and updated_at=r.meeting_grant_version)
    then raise exception 'Google grant no longer current' using errcode='PT409'; end if;
  begin
    update public.appointments set meeting_url=p_url,meeting_created_at=now(),meeting_claim=null,meeting_claim_until=null,meeting_grant_version=null where id=r.id returning * into r;
  exception when unique_violation then raise exception 'Meeting URL already used' using errcode='PT409';
  end;
  return public.m07_projection(r,s,true);
end $$;
notify pgrst,'reload schema';
commit;
