-- M09: clinic-owned patient data. Shared authentication, isolated business records.
-- Fail atomically when existing animals were shared with several clinics;
-- an explicit data reconciliation is required rather than copying their information.
begin;
lock table public.pets,public.clinic_pets,public.clinic_memberships in access exclusive mode;
do $$
begin
  if exists(select 1 from public.clinic_pets group by pet_id having count(*)>1) then
    raise exception 'M09 requires reconciliation: pets already associated with multiple clinics';
  end if;
end $$;
alter table public.pets add column clinic_id uuid references public.clinics(id) on delete restrict;
update public.pets p set clinic_id=x.clinic_id from public.clinic_pets x where x.pet_id=p.id;
-- Unassociated pre-M09 profiles are retained, not transferred to another clinic.
alter table public.pets add constraint pets_tenant_owner_key unique(id,owner_id,clinic_id);
alter table public.clinic_pets add constraint clinic_pets_one_clinic unique(pet_id);
alter table public.clinic_pets add constraint clinic_pets_tenant_fk
  foreign key(pet_id,owner_id,clinic_id) references public.pets(id,owner_id,clinic_id) on delete restrict;
create index pets_clinic_owner_idx on public.pets(clinic_id,owner_id,name,id) where is_active;
create table public.clinic_client_profiles (
  clinic_id uuid not null,
  user_id uuid not null,
  full_name text check(full_name is null or char_length(btrim(full_name)) between 1 and 100),
  phone text check(phone is null or char_length(btrim(phone)) between 1 and 40),
  updated_at timestamptz not null default now(),
  primary key(clinic_id,user_id),
  foreign key(clinic_id,user_id) references public.clinic_memberships(clinic_id,user_id) on delete restrict
);
alter table public.clinic_client_profiles enable row level security;
revoke all on public.clinic_client_profiles from public,anon,authenticated;
-- Existing clinic clients previously exposed these contact fields to their own clinic.
insert into public.clinic_client_profiles(clinic_id,user_id,full_name,phone)
select m.clinic_id,m.user_id,nullif(left(btrim(p.full_name),100),''),nullif(left(btrim(p.phone),40),'')
from public.clinic_memberships m left join public.profiles p on p.id=m.user_id
where m.role='client' and exists(select 1 from public.clinic_pets x where x.clinic_id=m.clinic_id and x.owner_id=m.user_id);
create function public.m09_init_client_profile() returns trigger
language plpgsql security definer set search_path='' as $$
begin
  if new.role='client' then
    insert into public.clinic_client_profiles(clinic_id,user_id) values(new.clinic_id,new.user_id) on conflict do nothing;
  end if;
  return new;
end $$;
revoke all on function public.m09_init_client_profile() from public,anon,authenticated;
create trigger m09_init_client_profile after insert or update of role on public.clinic_memberships
for each row execute function public.m09_init_client_profile();

create function public.m09_host_clinic(p_hostname text) returns uuid
language sql stable security definer set search_path='' as $$
  select d.clinic_id from public.clinic_domains d join public.clinics c on c.id=d.clinic_id
  where d.hostname=lower(btrim(p_hostname)) and d.status='active' and d.verified_at is not null and c.is_active
$$;
revoke all on function public.m09_host_clinic(text) from public,anon,authenticated;

create function public.m09_account_context(p_hostname text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare data jsonb; cid uuid; members jsonb; invitations jsonb;
begin
  data:=public.m03_account_context();
  cid:=public.m09_host_clinic(p_hostname);
  if p_hostname is not null and cid is null then raise exception 'Unknown clinic domain' using errcode='42501'; end if;
  select coalesce(jsonb_agg(m),'[]'::jsonb) into members from jsonb_array_elements(data->'memberships') m
  where case when cid is null then m->>'role'<>'client' else (m->>'clinicId')::uuid=cid end;
  select coalesce(jsonb_agg(i),'[]'::jsonb) into invitations from jsonb_array_elements(data->'invitations') i
  where cid is null or (i->>'clinicId')::uuid=cid;
  return data || jsonb_build_object('memberships',members,'invitations',invitations,
    'globalRole',case when cid is null then data->>'globalRole' else 'user' end);
end $$;
revoke all on function public.m03_account_context() from public,anon,authenticated;
revoke all on function public.m09_account_context(text) from public,anon,authenticated;
grant execute on function public.m09_account_context(text) to authenticated;

create function public.m09_client_scope(p_hostname text) returns uuid
language plpgsql stable security definer set search_path='' as $$
declare a record; cid uuid;
begin
  select * into a from public.m03_actor();
  if not found then raise exception 'Verified active account required' using errcode='42501'; end if;
  cid:=public.m09_host_clinic(p_hostname);
  if cid is null or not exists(select 1 from public.clinic_memberships m where m.clinic_id=cid and m.user_id=a.id and m.role='client' and m.is_active)
    then raise exception 'Active clinic client required' using errcode='42501'; end if;
  return cid;
end $$;
revoke all on function public.m09_client_scope(text) from public,anon,authenticated;

create function public.m09_client_profile(p_hostname text,p_action text,p_full_name text default null,p_phone text default null) returns jsonb
language plpgsql security definer set search_path='' as $$
declare cid uuid; uid uuid:=auth.uid(); r public.clinic_client_profiles%rowtype;
begin
  cid:=public.m09_client_scope(p_hostname);
  if p_action='save' then
    p_full_name:=nullif(btrim(p_full_name),''); p_phone:=nullif(btrim(p_phone),'');
    if p_full_name is null or char_length(p_full_name)>100 or char_length(p_phone)>40
      then raise exception 'Invalid contact data' using errcode='22023'; end if;
    insert into public.clinic_client_profiles(clinic_id,user_id,full_name,phone) values(cid,uid,p_full_name,p_phone)
    on conflict(clinic_id,user_id) do update set full_name=excluded.full_name,phone=excluded.phone,updated_at=now();
  elsif p_action is distinct from 'get' then raise exception 'Invalid action' using errcode='22023';
  end if;
  select * into r from public.clinic_client_profiles x where x.clinic_id=cid and x.user_id=uid;
  return jsonb_build_object('fullName',r.full_name,'phone',r.phone);
end $$;
revoke all on function public.m09_client_profile(text,text,text,text) from public,anon,authenticated;
grant execute on function public.m09_client_profile(text,text,text,text) to authenticated;
create or replace function public.m05_pets(p_action text,p_pet_id uuid default null,p_name text default null,
  p_species text default null,p_breed text default null,p_age integer default null,p_age_unit text default null,
  p_conditions boolean default null,p_clinic_id uuid default null,p_limit integer default 50,p_offset integer default 0)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare a record; p public.pets%rowtype; result jsonb; total bigint;
begin
  select * into a from public.m03_actor();
  if not found then raise exception 'Verified active account required' using errcode='42501'; end if;
  if p_action is null or p_action not in ('list','get','create','update','archive')
    then raise exception 'Invalid action' using errcode='22023'; end if;
  if p_clinic_id is null or not exists(select 1 from public.clinic_memberships m join public.clinics c on c.id=m.clinic_id
    where m.clinic_id=p_clinic_id and m.user_id=a.id and m.is_active and m.role='client' and c.is_active)
    then raise exception 'Active client membership required' using errcode='42501'; end if;
  if p_action='list' then
    if p_limit is null or p_limit not between 1 and 100 or p_offset is null or p_offset not between 0 and 100000
      then raise exception 'Invalid pagination' using errcode='22023'; end if;
    select count(*) into total from public.pets t where t.owner_id=a.id and t.clinic_id=p_clinic_id and t.is_active;
    select coalesce(jsonb_agg(public.m05_family_pet(t.pet) order by t.name,t.id),'[]'::jsonb) into result
      from (select t as pet,t.name,t.id from public.pets t where t.owner_id=a.id and t.clinic_id=p_clinic_id and t.is_active order by t.name,t.id
        limit p_limit offset p_offset) t;
    return jsonb_build_object('items',result,'total',total,'limit',p_limit,'offset',p_offset);
  end if;

  -- Serialize membership/clinic changes and pet writes using the existing clinic lock order.
  perform 1 from public.clinics c where c.id=p_clinic_id and c.is_active for update;
  if not found or not exists(select 1 from public.clinic_memberships m where m.clinic_id=p_clinic_id and m.user_id=a.id and m.is_active and m.role='client')
    then raise exception 'Active client membership required' using errcode='42501'; end if;
  if p_action<>'create' then
    select * into p from public.pets t where t.id=p_pet_id and t.owner_id=a.id and t.clinic_id=p_clinic_id
      and (t.is_active or p_action='archive') for update;
    if not found then return null; end if;
  end if;
  if p_action in ('create','update') then
    p_name:=nullif(btrim(p_name),''); p_species:=nullif(btrim(p_species),''); p_breed:=nullif(btrim(p_breed),'');
    if p_name is null or char_length(p_name)>100 or p_species is null or char_length(p_species)>80
      or char_length(p_breed)>100 or p_age is null or p_age<0 or p_age>1200
      or p_age_unit is null or p_age_unit not in ('years','months') or (p_age_unit='years' and p_age>100)
      or p_conditions is null then raise exception 'Invalid pet data' using errcode='22023'; end if;
    if p_action='create' then
      insert into public.profiles(id) values(a.id) on conflict do nothing;
      insert into public.pets(clinic_id,owner_id,name,species,breed,age,age_unit,preexisting_conditions)
      values(p_clinic_id,a.id,p_name,p_species,p_breed,p_age,p_age_unit,p_conditions) returning * into p;
      insert into public.clinic_pets(clinic_id,pet_id,owner_id) values(p_clinic_id,p.id,a.id);
    else
      update public.pets t set name=p_name,species=p_species,breed=p_breed,age=p_age,
        age_unit=p_age_unit,preexisting_conditions=p_conditions,updated_at=now()
      where t.id=p.id returning * into p;
    end if;
  elsif p_action='archive' then
    update public.pets t set is_active=false,updated_at=now() where t.id=p.id and t.is_active returning * into p;
    return jsonb_build_object('id',p_pet_id,'isActive',false);
  end if;
  return public.m05_family_pet(p);
end;
$$;
revoke all on function public.m05_pets(text,uuid,text,text,text,integer,text,boolean,uuid,integer,integer) from public,anon,authenticated;
create function public.m09_pets(p_hostname text,p_action text,p_pet_id uuid default null,p_name text default null,
  p_species text default null,p_breed text default null,p_age integer default null,p_age_unit text default null,
  p_conditions boolean default null,p_limit integer default 50,p_offset integer default 0) returns jsonb
language plpgsql security definer set search_path='' as $$
declare cid uuid;
begin
  cid:=public.m09_client_scope(p_hostname);
  return public.m05_pets(p_action,p_pet_id,p_name,p_species,p_breed,p_age,p_age_unit,p_conditions,cid,p_limit,p_offset);
end $$;
revoke all on function public.m09_pets(text,text,uuid,text,text,text,integer,text,boolean,integer,integer) from public,anon,authenticated;
grant execute on function public.m09_pets(text,text,uuid,text,text,text,integer,text,boolean,integer,integer) to authenticated;
create or replace function public.m05_patients(p_clinic_id uuid,p_pet_id uuid default null,p_query text default '',
  p_limit integer default 50,p_offset integer default 0) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare a record; staff_role text; result jsonb; total bigint;
begin
  select * into a from public.m03_actor();
  if not found then raise exception 'Verified active account required' using errcode='42501'; end if;
  select m.role into staff_role from public.clinic_memberships m join public.clinics c on c.id=m.clinic_id
    where m.clinic_id=p_clinic_id and m.user_id=a.id and m.is_active and c.is_active
    and m.role in ('owner','manager','veterinarian','receptionist','operator');
  if not found then raise exception 'Staff membership required' using errcode='42501'; end if;
  p_query:=coalesce(btrim(p_query),'');
  if char_length(p_query)>100 or p_limit is null or p_limit not between 1 and 100
    or p_offset is null or p_offset not between 0 and 100000 then
    raise exception 'Invalid filter' using errcode='22023';
  end if;
  with permitted as (
    select t.id,t.name,t.species,t.breed,t.age,t.age_unit,t.preexisting_conditions,t.updated_at,
      u.id owner_id,u.email,cp.full_name,cp.phone
      from public.clinic_pets x
      join public.pets t on t.id=x.pet_id and t.owner_id=x.owner_id and t.is_active
      join public.clinic_memberships m on m.clinic_id=x.clinic_id and m.user_id=x.owner_id and m.is_active and m.role='client'
      join auth.users u on u.id=x.owner_id and u.email_confirmed_at is not null and u.deleted_at is null
        and (u.banned_until is null or u.banned_until<=now())
      join public.profiles p on p.id=u.id and p.is_active
      left join public.clinic_client_profiles cp on cp.clinic_id=x.clinic_id and cp.user_id=x.owner_id
      where x.clinic_id=p_clinic_id and x.is_active and (p_pet_id is null or t.id=p_pet_id)
        and (p_pet_id is not null or p_query='' or strpos(lower(t.name),lower(p_query))>0
          or strpos(lower(coalesce(cp.full_name,'')),lower(p_query))>0
          or strpos(lower(coalesce(u.email,'')),lower(p_query))>0)
  ), paged as (
    select * from permitted order by name,id limit p_limit offset (case when p_pet_id is null then p_offset else 0 end)
  )
  select (select count(*) from permitted),coalesce(jsonb_agg(jsonb_build_object(
    'id',x.id,'name',x.name,'species',x.species,'breed',x.breed,'age',x.age,'ageUnit',x.age_unit,
    'preexistingConditions',case when staff_role in ('owner','veterinarian','operator') then x.preexisting_conditions else null end,
    'updatedAt',x.updated_at,'owner',jsonb_build_object('id',x.owner_id,'email',x.email,'fullName',x.full_name,'phone',x.phone))
    order by x.name,x.id),'[]'::jsonb) into total,result from paged x;
  if p_pet_id is not null then return result->0; end if;
  return jsonb_build_object('items',result,'total',total,'limit',p_limit,'offset',p_offset);
end;
$$;
create or replace function public.m07_reserve(p_clinic_id uuid,p_slot_id uuid,p_pet_id uuid) returns jsonb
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
  select coalesce(nullif(btrim(x.full_name),''),'Familia sin nombre registrado') into client_label from public.clinic_client_profiles x where x.clinic_id=p_clinic_id and x.user_id=a.id;
  insert into public.appointments(slot_id,clinic_id,pet_id,client_id,pet_name,client_name,clinic_name,review_until,updated_by)
    values(s.id,c.id,p.id,a.id,p.name,coalesce(client_label,'Familia sin nombre registrado'),c.name,
      least(s.starts_at,now()+make_interval(mins=>least(c.review_minutes,10080))),a.id) returning * into r;
  return public.m07_projection(r,s,false);
end $$;

-- Family history uses the clinic from the verified hostname, not the pet ID alone.
revoke all on function public.m06_history(uuid,uuid,integer,integer) from public,anon,authenticated;
create function public.m09_family_history(p_hostname text,p_pet_id uuid,p_limit integer default 20,p_offset integer default 0) returns jsonb
language plpgsql security definer set search_path='' as $$
declare cid uuid;
begin
  cid:=public.m09_client_scope(p_hostname);
  if not exists(select 1 from public.pets p where p.id=p_pet_id and p.clinic_id=cid and p.owner_id=auth.uid() and p.is_active) then return null; end if;
  return public.m06_history(p_pet_id,null,p_limit,p_offset);
end $$;
revoke all on function public.m09_family_history(text,uuid,integer,integer) from public,anon,authenticated;
grant execute on function public.m09_family_history(text,uuid,integer,integer) to authenticated;
create function public.m09_staff_history(p_pet_id uuid,p_clinic_id uuid,p_limit integer default 20,p_offset integer default 0) returns jsonb
language plpgsql security definer set search_path='' as $$
begin
  if p_clinic_id is null then raise exception 'Missing clinic' using errcode='22023'; end if;
  return public.m06_history(p_pet_id,p_clinic_id,p_limit,p_offset);
end $$;
revoke all on function public.m09_staff_history(uuid,uuid,integer,integer) from public,anon,authenticated;
grant execute on function public.m09_staff_history(uuid,uuid,integer,integer) to authenticated;
create function public.m09_my_appointments(p_hostname text,p_from timestamptz,p_to timestamptz) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare a record; cid uuid;
begin
  cid:=public.m09_client_scope(p_hostname);
  select * into a from public.m03_actor();
  if not found then raise exception 'Verified active account required' using errcode='42501'; end if;
  if p_from is null or p_to is null or not isfinite(p_from) or not isfinite(p_to) or p_to<=p_from or p_to-p_from>interval '32 days'
    then raise exception 'Invalid date range' using errcode='22023'; end if;
  return coalesce((select jsonb_agg(public.m07_projection(r,s,false) order by s.starts_at,r.id)
    from public.appointments r join public.appointment_slots s on s.id=r.slot_id
    where r.clinic_id=cid and r.client_id=a.id and s.starts_at>=p_from and s.starts_at<p_to),'[]'::jsonb);
end $$;
revoke all on function public.m07_my_appointments(timestamptz,timestamptz) from public,anon,authenticated;
revoke all on function public.m09_my_appointments(text,timestamptz,timestamptz) from public,anon,authenticated;
grant execute on function public.m09_my_appointments(text,timestamptz,timestamptz) to authenticated;
create function public.m09_accept_invitation(p_hostname text,p_invitation_id uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
declare cid uuid; a record;
begin
  if p_hostname is not null then
    cid:=public.m09_host_clinic(p_hostname);
    select * into a from public.m03_actor();
    if cid is null or not exists(select 1 from public.clinic_invitations i where i.id=p_invitation_id and i.clinic_id=cid and i.email=a.email) then
      raise exception 'Invitation does not belong to this clinic' using errcode='42501';
    end if;
  end if;
  return public.m03_invites('accept',p_invitation_id=>p_invitation_id);
end $$;
revoke all on function public.m09_accept_invitation(text,uuid) from public,anon,authenticated;
grant execute on function public.m09_accept_invitation(text,uuid) to authenticated;
notify pgrst,'reload schema';
commit;
