-- M05: family-owned pets and explicit, revocable links to clinic memberships.
-- No direct table grants; every RPC obtains auth.uid() and checks live permissions.
begin;

create table public.pets (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references public.profiles(id) on delete restrict,
  name text not null check (char_length(btrim(name)) between 1 and 100),
  species text not null check (char_length(btrim(species)) between 1 and 80),
  breed text check (breed is null or char_length(btrim(breed)) between 1 and 100),
  age integer not null check (age between 0 and 1200),
  age_unit text not null check (age_unit in ('years','months')),
  preexisting_conditions boolean not null,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (id,owner_id),
  check (age_unit <> 'years' or age <= 100)
);
create index pets_owner_idx on public.pets(owner_id,name,id) where is_active;

create table public.clinic_pets (
  clinic_id uuid not null,
  pet_id uuid not null,
  owner_id uuid not null,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  primary key (clinic_id,pet_id),
  foreign key (pet_id,owner_id) references public.pets(id,owner_id) on delete restrict,
  foreign key (clinic_id,owner_id) references public.clinic_memberships(clinic_id,user_id) on delete restrict
);
create index clinic_pets_owner_idx on public.clinic_pets(owner_id,pet_id) where is_active;
alter table public.pets enable row level security;
alter table public.clinic_pets enable row level security;
revoke all on public.pets,public.clinic_pets from public,anon,authenticated;

-- Internal projection for the owner only. Do not reuse it for staff: it exposes
-- the animal's other associations, even if those clinics are suspended.
create function public.m05_family_pet(p public.pets) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('id',p.id,'name',p.name,'species',p.species,'breed',p.breed,
    'age',p.age,'ageUnit',p.age_unit,'preexistingConditions',p.preexisting_conditions,
    'createdAt',p.created_at,'updatedAt',p.updated_at,
    'clinics',coalesce((select jsonb_agg(jsonb_build_object('clinicId',c.id,'clinicName',c.name,
      'isAvailable',c.is_active and m.is_active and m.role='client') order by c.name,c.id)
      from public.clinic_pets x join public.clinics c on c.id=x.clinic_id
      join public.clinic_memberships m on m.clinic_id=x.clinic_id and m.user_id=x.owner_id
      where x.pet_id=p.id and x.owner_id=p.owner_id and x.is_active),'[]'::jsonb))
$$;
revoke all on function public.m05_family_pet(public.pets) from public,anon,authenticated;

create function public.m05_pets(p_action text,p_pet_id uuid default null,p_name text default null,
  p_species text default null,p_breed text default null,p_age integer default null,p_age_unit text default null,
  p_conditions boolean default null,p_clinic_id uuid default null,p_limit integer default 50,p_offset integer default 0)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare a record; p public.pets%rowtype; result jsonb; total bigint;
begin
  select * into a from public.m03_actor();
  if not found then raise exception 'Verified active account required' using errcode='42501'; end if;
  if p_action is null or p_action not in ('list','get','create','update','archive','link','unlink')
    then raise exception 'Invalid action' using errcode='22023'; end if;
  if p_action='list' then
    if p_limit is null or p_limit not between 1 and 100 or p_offset is null or p_offset not between 0 and 100000
      then raise exception 'Invalid pagination' using errcode='22023'; end if;
    select count(*) into total from public.pets t where t.owner_id=a.id and t.is_active;
    select coalesce(jsonb_agg(public.m05_family_pet(t.pet) order by t.name,t.id),'[]'::jsonb) into result
      from (select t as pet,t.name,t.id from public.pets t where t.owner_id=a.id and t.is_active order by t.name,t.id
        limit p_limit offset p_offset) t;
    return jsonb_build_object('items',result,'total',total,'limit',p_limit,'offset',p_offset);
  end if;

  -- Same clinic lock order as M03/M04. Check membership again after acquiring it.
  -- Unlink remains possible when a clinic is suspended (owner revokes sharing).
  if p_action in ('link','unlink') then
    if p_clinic_id is null then raise exception 'Missing clinic' using errcode='22023'; end if;
    perform 1 from public.clinics c where c.id=p_clinic_id for update;
    if not found then return null; end if;
  end if;
  if p_action<>'create' then
    select * into p from public.pets t where t.id=p_pet_id and t.owner_id=a.id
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
      insert into public.pets(owner_id,name,species,breed,age,age_unit,preexisting_conditions)
      values(a.id,p_name,p_species,p_breed,p_age,p_age_unit,p_conditions) returning * into p;
    else
      update public.pets t set name=p_name,species=p_species,breed=p_breed,age=p_age,
        age_unit=p_age_unit,preexisting_conditions=p_conditions,updated_at=now()
      where t.id=p.id returning * into p;
    end if;
  elsif p_action='archive' then
    update public.pets t set is_active=false,updated_at=now() where t.id=p.id and t.is_active returning * into p;
    return jsonb_build_object('id',p_pet_id,'isActive',false);
  elsif p_action='link' then
    if not exists(select 1 from public.clinic_memberships m join public.clinics c on c.id=m.clinic_id
      where m.clinic_id=p_clinic_id and m.user_id=a.id and m.is_active and m.role='client' and c.is_active)
      then raise exception 'Active client membership required' using errcode='42501'; end if;
    insert into public.clinic_pets as x(clinic_id,pet_id,owner_id) values(p_clinic_id,p.id,a.id)
      on conflict(clinic_id,pet_id) do update set is_active=true,updated_at=now() where not x.is_active;
  elsif p_action='unlink' then
    update public.clinic_pets x set is_active=false,updated_at=now()
    where x.clinic_id=p_clinic_id and x.pet_id=p.id and x.owner_id=a.id and x.is_active;
  end if;
  return public.m05_family_pet(p);
end;
$$;
revoke all on function public.m05_pets(text,uuid,text,text,text,integer,text,boolean,uuid,integer,integer) from public,anon,authenticated;
grant execute on function public.m05_pets(text,uuid,text,text,text,integer,text,boolean,uuid,integer,integer) to authenticated;

-- Clinic staff see only animals explicitly shared by live CLIENT memberships in
-- their own active clinic. A platform superadmin has no automatic clinical access.
-- Reception/management gets basic profile/contact, not the health flag.
create function public.m05_patients(p_clinic_id uuid,p_pet_id uuid default null,p_query text default '',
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
      u.id owner_id,u.email,p.full_name,p.phone
      from public.clinic_pets x
      join public.pets t on t.id=x.pet_id and t.owner_id=x.owner_id and t.is_active
      join public.clinic_memberships m on m.clinic_id=x.clinic_id and m.user_id=x.owner_id and m.is_active and m.role='client'
      join auth.users u on u.id=x.owner_id and u.email_confirmed_at is not null and u.deleted_at is null
        and (u.banned_until is null or u.banned_until<=now())
      join public.profiles p on p.id=u.id and p.is_active
      where x.clinic_id=p_clinic_id and x.is_active and (p_pet_id is null or t.id=p_pet_id)
        and (p_pet_id is not null or p_query='' or strpos(lower(t.name),lower(p_query))>0
          or strpos(lower(coalesce(p.full_name,'')),lower(p_query))>0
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
revoke all on function public.m05_patients(uuid,uuid,text,integer,integer) from public,anon,authenticated;
grant execute on function public.m05_patients(uuid,uuid,text,integer,integer) to authenticated;
notify pgrst,'reload schema';
commit;
