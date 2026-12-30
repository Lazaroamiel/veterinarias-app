-- M08: Google Meet rooms, per-clinic provider grants, and scoped room publication.
begin;
alter table public.appointments
  add column meeting_url text unique check (meeting_url ~ '^https://meet[.]google[.]com/[a-z]{3}-[a-z]{4}-[a-z]{3}$'),
  add column meeting_created_at timestamptz,
  add column meeting_claim uuid,
  add column meeting_claim_until timestamptz,
  add column meeting_grant_version timestamptz;
create table public.meet_connections (
  clinic_id uuid not null,
  provider_id uuid not null,
  sealed_token text not null check (length(sealed_token) between 40 and 8192 and sealed_token ~ '^[A-Za-z0-9_-]+$'),
  updated_at timestamptz not null default now(),
  primary key(clinic_id,provider_id),
  foreign key(clinic_id,provider_id) references public.clinic_memberships(clinic_id,user_id) on delete cascade
);
alter table public.meet_connections enable row level security;
revoke all on public.meet_connections from public,anon,authenticated;
-- Only the deployment operator can install a hash of a randomly generated backend proof.
-- The proof is distinct from the encryption key. Until installed automatic generation cannot join.
create table public.meet_backend_key (id boolean primary key default true check(id), proof_hash text not null check(proof_hash ~ '^[0-9a-f]{64}$'));
alter table public.meet_backend_key enable row level security;
revoke all on public.meet_backend_key from public,anon,authenticated;
create function public.m08_backend_authorized(p_proof text) returns boolean
language sql stable security definer set search_path='' as $$
  select p_proof is not null and length(p_proof) between 40 and 128 and exists(
    select 1 from public.meet_backend_key where id and proof_hash=pg_catalog.encode(pg_catalog.sha256(pg_catalog.convert_to(p_proof,'UTF8')),'hex'))
$$;
revoke all on function public.m08_backend_authorized(text) from public,anon,authenticated;

-- The app uses the same authorization as the agenda, and suppresses old or revoked links.
create function public.m08_room_eligible(r public.appointments,s public.appointment_slots) returns boolean
language sql stable security definer set search_path='' as $$
  select r.status='confirmed' and s.modality='virtual' and s.withdrawn_at is null
    and s.ends_at+interval '30 minutes'>now()
    and exists(select 1 from public.clinics c where c.id=r.clinic_id and c.is_active)
    and public.m07_provider_active(r.clinic_id,s.provider_id)
    and exists(select 1 from public.clinic_pets x join public.pets p on p.id=x.pet_id and p.is_active
      join public.clinic_memberships m on m.clinic_id=x.clinic_id and m.user_id=x.owner_id and m.is_active and m.role='client'
      join public.profiles pr on pr.id=x.owner_id and pr.is_active
      join auth.users u on u.id=x.owner_id and u.email_confirmed_at is not null and u.deleted_at is null and (u.banned_until is null or u.banned_until<=now())
      where x.clinic_id=r.clinic_id and x.pet_id=r.pet_id and x.owner_id=r.client_id and x.is_active)
$$;
revoke all on function public.m08_room_eligible(public.appointments,public.appointment_slots) from public,anon,authenticated;

create or replace function public.m07_projection(r public.appointments,s public.appointment_slots,p_staff boolean) returns jsonb
language sql stable security definer set search_path='' as $$
  select jsonb_build_object('id',r.id,'slotId',s.id,'clinicId',r.clinic_id,'clinicName',r.clinic_name,
    'petId',r.pet_id,'petName',r.pet_name,'providerName',s.provider_name,'startsAt',s.starts_at,'endsAt',s.ends_at,
    'modality',s.modality,'status',public.m07_status(r),'reviewUntil',r.review_until,'createdAt',r.created_at,
    'meetingUrl',case when public.m08_room_eligible(r,s) then r.meeting_url else null end)
    || case when p_staff then jsonb_build_object('clientName',r.client_name) else '{}'::jsonb end
$$;

-- A grant belongs to one professional in one clinic. Only that professional can attach/disconnect it.
-- Ciphertext is AES-GCM encrypted by the API, with clinic/provider as associated data.
create function public.m08_connection(p_clinic_id uuid,p_action text,p_sealed text default null,p_proof text default null) returns jsonb
language plpgsql security definer set search_path='' as $$
declare a record;
begin
  select * into a from public.m03_actor();
  if not found then raise exception 'Verified account required' using errcode='42501'; end if;
  if p_action not in ('status','save','disconnect') or p_action is null then raise exception 'Invalid action' using errcode='22023'; end if;
  if p_action='disconnect' then
    -- A revoked professional may still remove their own grant.
    delete from public.meet_connections where clinic_id=p_clinic_id and provider_id=a.id;
    return jsonb_build_object('connected',false);
  end if;
  perform 1 from public.clinics c where c.id=p_clinic_id and c.is_active for update;
  if not found or not public.m07_provider_active(p_clinic_id,a.id) then raise exception 'Active provider required' using errcode='42501'; end if;
  if p_action='save' then
    if not public.m08_backend_authorized(p_proof) then raise exception 'Backend proof required' using errcode='42501'; end if;
    if p_sealed is null or length(p_sealed) not between 40 and 8192 or p_sealed !~ '^[A-Za-z0-9_-]+$' then raise exception 'Invalid grant' using errcode='22023'; end if;
    insert into public.meet_connections(clinic_id,provider_id,sealed_token) values(p_clinic_id,a.id,p_sealed)
    on conflict(clinic_id,provider_id) do update set sealed_token=excluded.sealed_token,updated_at=now();
  end if;
  return jsonb_build_object('connected',exists(select 1 from public.meet_connections where clinic_id=p_clinic_id and provider_id=a.id));
end $$;
revoke all on function public.m08_connection(uuid,text,text,text) from public,anon,authenticated;
grant execute on function public.m08_connection(uuid,text,text,text) to authenticated;

-- One active claim per appointment prevents competing Google requests.
-- Ciphertext is available only with the deployment proof AND an authorized staff session for this appointment;
-- it is never included in agenda projections or any API response to the browser.
create function public.m08_room(p_clinic_id uuid,p_appointment_id uuid,p_action text,p_claim uuid default null,p_url text default null,p_proof text default null)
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
    return jsonb_build_object('claim',r.meeting_claim,'providerId',s.provider_id,'sealedToken',sealed);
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
revoke all on function public.m08_room(uuid,uuid,text,uuid,text,text) from public,anon,authenticated;
grant execute on function public.m08_room(uuid,uuid,text,uuid,text,text) to authenticated;

notify pgrst,'reload schema';
commit;
