-- M07: real clinic calendars, expiring requests and serialized booking.
begin;
create table public.appointment_slots (
  id uuid primary key default gen_random_uuid(),
  clinic_id uuid not null references public.clinics(id) on delete restrict,
  provider_id uuid not null,
  provider_name text not null,
  starts_at timestamptz not null,
  ends_at timestamptz not null check (ends_at > starts_at),
  modality text not null check (modality in ('in-person','virtual')),
  created_by uuid not null references auth.users(id) on delete restrict,
  created_at timestamptz not null default now(),
  withdrawn_at timestamptz,
  unique (id,clinic_id),
  foreign key (clinic_id,provider_id) references public.clinic_memberships(clinic_id,user_id) on delete restrict
);
create index appointment_slots_clinic_idx on public.appointment_slots(clinic_id,starts_at,id);
create index appointment_slots_provider_idx on public.appointment_slots(provider_id,starts_at,ends_at) where withdrawn_at is null;

create table public.appointments (
  id uuid primary key default gen_random_uuid(),
  slot_id uuid not null,
  clinic_id uuid not null,
  pet_id uuid not null,
  client_id uuid not null,
  pet_name text not null,
  client_name text not null,
  clinic_name text not null,
  status text not null default 'pending' check (status in ('pending','confirmed','cancelled','expired','completed','no_show')),
  review_until timestamptz not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  updated_by uuid not null references auth.users(id) on delete restrict,
  foreign key (slot_id,clinic_id) references public.appointment_slots(id,clinic_id) on delete restrict,
  foreign key (pet_id,client_id) references public.pets(id,owner_id) on delete restrict,
  foreign key (clinic_id,pet_id) references public.clinic_pets(clinic_id,pet_id) on delete restrict
);
create unique index appointments_slot_active_uq on public.appointments(slot_id) where status in ('pending','confirmed');
create index appointments_family_idx on public.appointments(client_id,created_at desc);
create index appointments_pet_idx on public.appointments(pet_id) where status in ('pending','confirmed');
alter table public.appointment_slots enable row level security;
alter table public.appointments enable row level security;
revoke all on public.appointment_slots,public.appointments from public,anon,authenticated;

create function public.m07_provider_active(p_clinic uuid,p_provider uuid) returns boolean
language sql stable security definer set search_path='' as $$
  select exists(select 1 from public.clinic_memberships m join auth.users u on u.id=m.user_id
    join public.profiles p on p.id=u.id and p.is_active
    where m.clinic_id=p_clinic and m.user_id=p_provider and m.is_active and m.role in ('owner','veterinarian')
      and u.email_confirmed_at is not null and u.deleted_at is null and (u.banned_until is null or u.banned_until<=now()))
$$;
revoke all on function public.m07_provider_active(uuid,uuid) from public,anon,authenticated;

create function public.m07_role(p_clinic uuid,p_actor uuid) returns text
language sql stable security definer set search_path='' as $$
  select m.role from public.clinic_memberships m join public.clinics c on c.id=m.clinic_id
    where m.clinic_id=p_clinic and m.user_id=p_actor and m.is_active and c.is_active
$$;
revoke all on function public.m07_role(uuid,uuid) from public,anon,authenticated;

create function public.m07_status(r public.appointments) returns text
language sql stable security definer set search_path='' as $$
  select case when r.status='pending' and r.review_until<=now() then 'expired' else r.status end
$$;
revoke all on function public.m07_status(public.appointments) from public,anon,authenticated;

create function public.m07_projection(r public.appointments,s public.appointment_slots,p_staff boolean) returns jsonb
language sql stable security definer set search_path='' as $$
  select jsonb_build_object('id',r.id,'slotId',s.id,'clinicId',r.clinic_id,'clinicName',r.clinic_name,
    'petId',r.pet_id,'petName',r.pet_name,'providerName',s.provider_name,'startsAt',s.starts_at,'endsAt',s.ends_at,
    'modality',s.modality,'status',public.m07_status(r),'reviewUntil',r.review_until,'createdAt',r.created_at)
    || case when p_staff then jsonb_build_object('clientName',r.client_name) else '{}'::jsonb end
$$;
revoke all on function public.m07_projection(public.appointments,public.appointment_slots,boolean) from public,anon,authenticated;

create function public.m07_providers(p_clinic_id uuid) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare a record; actor_role text;
begin
  select * into a from public.m03_actor();
  if not found then raise exception 'Verified active account required' using errcode='42501'; end if;
  actor_role:=public.m07_role(p_clinic_id,a.id);
  if actor_role is null then raise exception 'Membership required' using errcode='42501'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id',m.user_id,'name',coalesce(nullif(btrim(p.full_name),''),'Profesional sin nombre registrado')) order by p.full_name,m.user_id)
    from public.clinic_memberships m join public.profiles p on p.id=m.user_id
    where m.clinic_id=p_clinic_id and public.m07_provider_active(p_clinic_id,m.user_id)
      and (actor_role<>'veterinarian' or m.user_id=a.id)),'[]'::jsonb);
end $$;
revoke all on function public.m07_providers(uuid) from public,anon,authenticated;
grant execute on function public.m07_providers(uuid) to authenticated;

-- One local calendar day at a time (DST days may be 23 or 25 hours).
create function public.m07_slots(p_clinic_id uuid,p_from timestamptz,p_to timestamptz,p_provider_id uuid default null)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare a record; actor_role text; result jsonb; staff boolean;
begin
  select * into a from public.m03_actor();
  if not found then raise exception 'Verified active account required' using errcode='42501'; end if;
  actor_role:=public.m07_role(p_clinic_id,a.id);
  if actor_role is null then raise exception 'Membership required' using errcode='42501'; end if;
  if p_from is null or p_to is null or not isfinite(p_from) or not isfinite(p_to) or p_to<=p_from or p_to-p_from>interval '26 hours'
    then raise exception 'Invalid day range' using errcode='22023'; end if;
  staff:=actor_role<>'client';
  with rows as (
    select s, r.item as r, case
      when s.withdrawn_at is not null then 'withdrawn'
      when (r.item).id is not null and public.m07_status(r.item) in ('pending','confirmed') then 'reserved'
      when s.starts_at<=now() then 'past'
      when not public.m07_provider_active(s.clinic_id,s.provider_id) then 'unavailable'
      else 'available' end availability
    from public.appointment_slots s
    left join lateral (select x as item from public.appointments x where x.slot_id=s.id
      order by (public.m07_status(x) in ('pending','confirmed')) desc,x.created_at desc,x.id desc limit 1) r on true
    where s.clinic_id=p_clinic_id and s.starts_at>=p_from and s.starts_at<p_to
      and (p_provider_id is null or s.provider_id=p_provider_id)
      and (actor_role<>'veterinarian' or s.provider_id=a.id)
  )
  select coalesce(jsonb_agg(jsonb_build_object('id',(x.s).id,'providerId',(x.s).provider_id,'providerName',(x.s).provider_name,
    'startsAt',(x.s).starts_at,'endsAt',(x.s).ends_at,'modality',(x.s).modality,'availability',x.availability)
    || case when staff then jsonb_build_object('appointment',case when (x.r).id is not null then public.m07_projection(x.r,x.s,true) else null end) else '{}'::jsonb end
    order by (x.s).starts_at,(x.s).id),'[]'::jsonb) into result
    from rows x where staff or x.availability='available';
  return result;
end $$;
revoke all on function public.m07_slots(uuid,timestamptz,timestamptz,uuid) from public,anon,authenticated;
grant execute on function public.m07_slots(uuid,timestamptz,timestamptz,uuid) to authenticated;

create function public.m07_publish(p_clinic_id uuid,p_provider_id uuid,p_starts_at timestamptz,p_minutes integer,p_count integer,p_modality text)
returns jsonb language plpgsql security definer set search_path='' as $$
declare a record; actor_role text; provider_label text; stop_at timestamptz; n integer;
begin
  select * into a from public.m03_actor();
  if not found then raise exception 'Verified active account required' using errcode='42501'; end if;
  if p_provider_id is null or p_starts_at is null or not isfinite(p_starts_at)
    or p_minutes is null or p_minutes not between 15 and 180 or p_count is null or p_count not between 1 and 16
    or p_modality is null or p_modality not in ('in-person','virtual') then raise exception 'Invalid slot data' using errcode='22023'; end if;
  stop_at:=p_starts_at+make_interval(mins=>p_minutes*p_count);
  if p_starts_at<=now() or stop_at>now()+interval '365 days' or p_minutes*p_count>720 then raise exception 'Invalid slot range' using errcode='22023'; end if;
  perform 1 from public.clinics c where c.id=p_clinic_id and c.is_active for update;
  actor_role:=public.m07_role(p_clinic_id,a.id);
  if actor_role is null or actor_role='client' or (actor_role='veterinarian' and p_provider_id<>a.id) then raise exception 'Scheduling staff required' using errcode='42501'; end if;
  if not public.m07_provider_active(p_clinic_id,p_provider_id) then raise exception 'Active provider required' using errcode='22023'; end if;
  -- Serializes this provider across ALL clinics; no cross-clinic data is returned.
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('m07-provider:'||p_provider_id::text,0));
  if exists(select 1 from public.appointment_slots s where s.provider_id=p_provider_id and s.withdrawn_at is null
    and s.starts_at<stop_at and s.ends_at>p_starts_at) then raise exception 'Overlapping availability' using errcode='PT409'; end if;
  select coalesce(nullif(btrim(p.full_name),''),'Profesional sin nombre registrado') into provider_label from public.profiles p where p.id=p_provider_id;
  for n in 0..p_count-1 loop
    insert into public.appointment_slots(clinic_id,provider_id,provider_name,starts_at,ends_at,modality,created_by)
    values(p_clinic_id,p_provider_id,provider_label,p_starts_at+make_interval(mins=>n*p_minutes),p_starts_at+make_interval(mins=>(n+1)*p_minutes),p_modality,a.id);
  end loop;
  return jsonb_build_object('count',p_count);
end $$;
revoke all on function public.m07_publish(uuid,uuid,timestamptz,integer,integer,text) from public,anon,authenticated;
grant execute on function public.m07_publish(uuid,uuid,timestamptz,integer,integer,text) to authenticated;

create function public.m07_withdraw(p_clinic_id uuid,p_slot_id uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
declare a record; actor_role text; s public.appointment_slots%rowtype;
begin
  select * into a from public.m03_actor();
  if not found then raise exception 'Verified active account required' using errcode='42501'; end if;
  perform 1 from public.clinics c where c.id=p_clinic_id and c.is_active for update;
  actor_role:=public.m07_role(p_clinic_id,a.id);
  if actor_role is null or actor_role='client' then raise exception 'Scheduling staff required' using errcode='42501'; end if;
  select * into s from public.appointment_slots x where x.id=p_slot_id and x.clinic_id=p_clinic_id for update;
  if not found or (actor_role='veterinarian' and s.provider_id<>a.id) then return null; end if;
  if s.withdrawn_at is not null then return jsonb_build_object('id',s.id,'withdrawn',true); end if;
  if s.starts_at<=now() or exists(select 1 from public.appointments r where r.slot_id=s.id and public.m07_status(r) in ('pending','confirmed'))
    then raise exception 'Slot has an active appointment or has started' using errcode='PT409'; end if;
  update public.appointment_slots set withdrawn_at=now() where id=s.id;
  return jsonb_build_object('id',s.id,'withdrawn',true);
end $$;
revoke all on function public.m07_withdraw(uuid,uuid) from public,anon,authenticated;
grant execute on function public.m07_withdraw(uuid,uuid) to authenticated;

create function public.m07_reserve(p_clinic_id uuid,p_slot_id uuid,p_pet_id uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
declare a record; c public.clinics%rowtype; s public.appointment_slots%rowtype; p public.pets%rowtype; r public.appointments%rowtype; client_label text;
begin
  select * into a from public.m03_actor();
  if not found then raise exception 'Verified active account required' using errcode='42501'; end if;
  select * into c from public.clinics x where x.id=p_clinic_id and x.is_active for update;
  if public.m07_role(p_clinic_id,a.id) is distinct from 'client' then raise exception 'Active client membership required' using errcode='42501'; end if;
  select * into s from public.appointment_slots x where x.id=p_slot_id and x.clinic_id=p_clinic_id for update;
  if not found then return null; end if;
  select * into p from public.pets x where x.id=p_pet_id and x.owner_id=a.id and x.is_active for update;
  if not found or not exists(select 1 from public.clinic_pets x where x.clinic_id=p_clinic_id and x.pet_id=p_pet_id and x.owner_id=a.id and x.is_active)
    then return null; end if;
  if s.withdrawn_at is not null or s.starts_at<=now() or not public.m07_provider_active(p_clinic_id,s.provider_id)
    then raise exception 'Slot unavailable' using errcode='PT409'; end if;
  update public.appointments x set status='expired',updated_at=now(),updated_by=a.id where x.slot_id=s.id and x.status='pending' and x.review_until<=now();
  select * into r from public.appointments x where x.slot_id=s.id and x.status in ('pending','confirmed');
  if found then
    if r.client_id=a.id and r.pet_id=p.id then return public.m07_projection(r,s,false); end if;
    raise exception 'Slot already reserved' using errcode='PT409';
  end if;
  -- The pet row lock also serializes simultaneous bookings in different clinics.
  if exists(select 1 from public.appointments x join public.appointment_slots y on y.id=x.slot_id
    where x.pet_id=p.id and public.m07_status(x) in ('pending','confirmed') and y.starts_at<s.ends_at and y.ends_at>s.starts_at)
    then raise exception 'Pet has an overlapping appointment' using errcode='PT409'; end if;
  select coalesce(nullif(btrim(x.full_name),''),'Familia sin nombre registrado') into client_label from public.profiles x where x.id=a.id;
  insert into public.appointments(slot_id,clinic_id,pet_id,client_id,pet_name,client_name,clinic_name,review_until,updated_by)
    values(s.id,c.id,p.id,a.id,p.name,coalesce(client_label,'Familia sin nombre registrado'),c.name,
      least(s.starts_at,now()+make_interval(mins=>least(c.review_minutes,10080))),a.id) returning * into r;
  return public.m07_projection(r,s,false);
end $$;
revoke all on function public.m07_reserve(uuid,uuid,uuid) from public,anon,authenticated;
grant execute on function public.m07_reserve(uuid,uuid,uuid) to authenticated;

create function public.m07_transition(p_clinic_id uuid,p_appointment_id uuid,p_action text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare a record; actor_role text; r public.appointments%rowtype; s public.appointment_slots%rowtype; target_status text; family boolean;
begin
  select * into a from public.m03_actor();
  if not found then raise exception 'Verified active account required' using errcode='42501'; end if;
  if p_action is null or p_action not in ('confirm','cancel','complete','no-show') then raise exception 'Invalid action' using errcode='22023'; end if;
  -- Even during suspension the family may revoke its own booking.
  perform 1 from public.clinics c where c.id=p_clinic_id for update;
  select * into r from public.appointments x where x.id=p_appointment_id and x.clinic_id=p_clinic_id for update;
  if not found then return null; end if;
  select * into s from public.appointment_slots x where x.id=r.slot_id;
  actor_role:=public.m07_role(p_clinic_id,a.id);
  family:=r.client_id=a.id and p_action='cancel';
  if not family and (actor_role is null or actor_role='client' or (actor_role='veterinarian' and s.provider_id<>a.id))
    then raise exception 'Appointment access denied' using errcode='42501'; end if;
  target_status:=case p_action when 'confirm' then 'confirmed' when 'cancel' then 'cancelled' when 'complete' then 'completed' else 'no_show' end;
  if r.status=target_status then return public.m07_projection(r,s,not family); end if;
  if p_action='confirm' then
    perform 1 from public.pets p where p.id=r.pet_id for update;
    if public.m07_status(r)<>'pending' or s.starts_at<=now() or s.withdrawn_at is not null
      or not public.m07_provider_active(p_clinic_id,s.provider_id)
      or not exists(select 1 from public.clinic_pets x join public.pets p on p.id=x.pet_id and p.is_active
        join public.clinic_memberships m on m.clinic_id=x.clinic_id and m.user_id=x.owner_id and m.is_active and m.role='client'
        join public.profiles pr on pr.id=x.owner_id and pr.is_active
        join auth.users u on u.id=x.owner_id and u.email_confirmed_at is not null and u.deleted_at is null and (u.banned_until is null or u.banned_until<=now())
        where x.clinic_id=p_clinic_id and x.pet_id=r.pet_id and x.is_active)
      then raise exception 'Appointment cannot be confirmed' using errcode='PT409'; end if;
  elsif p_action='cancel' then
    if public.m07_status(r) not in ('pending','confirmed') or (family and s.starts_at<=now())
      then raise exception 'Appointment cannot be cancelled' using errcode='PT409'; end if;
  else
    if r.status<>'confirmed' or s.starts_at>now() then raise exception 'Appointment has not started or is not confirmed' using errcode='PT409'; end if;
  end if;
  update public.appointments set status=target_status,updated_at=now(),updated_by=a.id where id=r.id returning * into r;
  return public.m07_projection(r,s,not family);
end $$;
revoke all on function public.m07_transition(uuid,uuid,text) from public,anon,authenticated;
grant execute on function public.m07_transition(uuid,uuid,text) to authenticated;

create function public.m07_my_appointments(p_from timestamptz,p_to timestamptz) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare a record;
begin
  select * into a from public.m03_actor();
  if not found then raise exception 'Verified active account required' using errcode='42501'; end if;
  if p_from is null or p_to is null or not isfinite(p_from) or not isfinite(p_to) or p_to<=p_from or p_to-p_from>interval '32 days'
    then raise exception 'Invalid date range' using errcode='22023'; end if;
  return coalesce((select jsonb_agg(public.m07_projection(r,s,false) order by s.starts_at,r.id)
    from public.appointments r join public.appointment_slots s on s.id=r.slot_id
    where r.client_id=a.id and s.starts_at>=p_from and s.starts_at<p_to),'[]'::jsonb);
end $$;
revoke all on function public.m07_my_appointments(timestamptz,timestamptz) from public,anon,authenticated;
grant execute on function public.m07_my_appointments(timestamptz,timestamptz) to authenticated;
notify pgrst,'reload schema';
commit;
