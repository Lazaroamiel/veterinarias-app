-- M03: clinic-scoped roles, verified-email invitations and client enrollment.
-- Existing global admin and the one legacy operator per clinic remain compatible.
begin;

alter table public.clinic_memberships
  add column role text not null default 'operator'
  check (role in ('operator','owner','manager','veterinarian','receptionist','client'));
drop index public.clinic_memberships_one_active_operator_idx;
create unique index clinic_memberships_one_active_operator_idx
  on public.clinic_memberships(clinic_id) where is_active and role = 'operator';

create table public.clinic_invitations (
  id uuid primary key default gen_random_uuid(),
  clinic_id uuid not null references public.clinics(id) on delete restrict,
  email text not null check (email = lower(btrim(email)) and char_length(email) <= 254
     and email ~ '^[^[:space:]@]+@[^[:space:]@]+[.][^[:space:]@]+$'),
  role text not null check (role in ('owner','manager','veterinarian','receptionist')),
  invited_by uuid not null references auth.users(id) on delete restrict,
  status text not null default 'pending' check(status in ('pending','accepted','revoked','expired')),
  created_at timestamptz not null default now(),
  expires_at timestamptz not null default (now() + interval '7 days'),
  accepted_by uuid references auth.users(id) on delete restrict,
  accepted_at timestamptz,
  check ((status = 'accepted') = (accepted_by is not null and accepted_at is not null))
);
create unique index clinic_invitations_pending_idx on public.clinic_invitations(clinic_id,email) where status = 'pending';
create index clinic_invitations_email_idx on public.clinic_invitations(email) where status = 'pending';
alter table public.clinic_invitations enable row level security;
revoke all on public.clinic_invitations from public, anon, authenticated;

-- Internal helpers are executable only by their owner. They never trust user_metadata.
create function public.m03_actor() returns table(id uuid, email text, is_superadmin boolean)
language sql stable security definer set search_path = '' as $$
  select u.id, lower(btrim(u.email)), coalesce(u.raw_app_meta_data ->> 'role' = 'superadmin',false)
  from auth.users u where u.id = auth.uid() and u.email_confirmed_at is not null
    and u.email is not null and u.deleted_at is null and (u.banned_until is null or u.banned_until <= now())
    and not exists (select 1 from public.profiles p where p.id = u.id and not p.is_active);
$$;
revoke all on function public.m03_actor() from public, anon, authenticated;

create function public.m03_can_manage(p_actor uuid,p_clinic uuid,p_target_role text) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from auth.users u
    left join public.clinic_memberships m on m.user_id = u.id and m.clinic_id = p_clinic and m.is_active
    where u.id = p_actor and u.email_confirmed_at is not null and u.deleted_at is null
      and (u.banned_until is null or u.banned_until <= now())
      and not exists (select 1 from public.profiles p where p.id = u.id and not p.is_active)
      and (
        u.raw_app_meta_data ->> 'role' = 'superadmin'
        or (m.role = 'owner' and p_target_role in ('manager','veterinarian','receptionist','team'))
        or (m.role = 'manager' and p_target_role in ('receptionist','team'))
      )
  );
$$;
revoke all on function public.m03_can_manage(uuid,uuid,text) from public, anon, authenticated;

-- Account context is always derived from the live DB and confirmed email.
create function public.m03_account_context() returns jsonb
language plpgsql security definer set search_path = '' as $$
declare a record; memberships jsonb; invitations jsonb;
begin
  select * into a from public.m03_actor();
  if not found then raise exception 'Verified active account required' using errcode='42501'; end if;
  select coalesce(jsonb_agg(jsonb_build_object('clinicId',c.id,'clinicName',c.name,'role',m.role)
    order by c.name,c.id),'[]'::jsonb) into memberships
  from public.clinic_memberships m join public.clinics c on c.id=m.clinic_id and c.is_active
  where m.user_id=a.id and m.is_active;
  select coalesce(jsonb_agg(jsonb_build_object('id',i.id,'clinicId',c.id,'clinicName',c.name,'role',i.role,'expiresAt',i.expires_at)
    order by i.created_at,i.id),'[]'::jsonb) into invitations
  from public.clinic_invitations i join public.clinics c on c.id=i.clinic_id and c.is_active
  where i.email=a.email and i.status='pending' and i.expires_at>now()
    and public.m03_can_manage(i.invited_by,i.clinic_id,i.role);
  return jsonb_build_object('userId',a.id,'email',a.email,'globalRole',case when a.is_superadmin then 'superadmin' else 'user' end,
    'memberships',memberships,'invitations',invitations);
end;
$$;
revoke all on function public.m03_account_context() from public, anon, authenticated;
grant execute on function public.m03_account_context() to authenticated;

create function public.m03_invites(p_action text,p_clinic_id uuid default null,p_email text default null,
  p_role text default null,p_invitation_id uuid default null) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare a record; i public.clinic_invitations%rowtype; m public.clinic_memberships%rowtype; result jsonb; cid uuid;
begin
  select * into a from public.m03_actor();
  if not found then raise exception 'Verified active account required' using errcode='42501'; end if;
  if p_action is null or p_action not in ('create','list','cancel','accept') then
    raise exception 'Invalid action' using errcode='22023';
  end if;
  if p_action='accept' then
    -- Learn only clinic of an invitation addressed to the authenticated email.
    select x.clinic_id into cid from public.clinic_invitations x where x.id=p_invitation_id and x.email=a.email;
    if not found then return null; end if;
  else
    cid := p_clinic_id;
  end if;
  -- Consistent clinic lock serializes invitation, membership, archive and join writers.
  perform 1 from public.clinics c where c.id=cid and c.is_active for update;
  if not found then return null; end if;
  if p_action='list' then
    if not public.m03_can_manage(a.id,cid,'team') then raise exception 'Forbidden' using errcode='42501'; end if;
    select coalesce(jsonb_agg(jsonb_build_object('id',x.id,'clinicId',x.clinic_id,'email',x.email,'role',x.role,
      'status',case when x.status='pending' and x.expires_at<=now() then 'expired' else x.status end,
      'createdAt',x.created_at,'expiresAt',x.expires_at) order by x.created_at desc),'[]'::jsonb) into result
    from public.clinic_invitations x where x.clinic_id=cid and public.m03_can_manage(a.id,cid,x.role);
    return result;
  elsif p_action='create' then
    p_email := lower(btrim(p_email));
    if p_role is null or p_role not in ('owner','manager','veterinarian','receptionist') or p_email is null
      or char_length(p_email)>254 or p_email !~ '^[^[:space:]@]+@[^[:space:]@]+[.][^[:space:]@]+$' then
      raise exception 'Invalid invitation' using errcode='22023';
    end if;
    if not public.m03_can_manage(a.id,cid,p_role) then raise exception 'Forbidden' using errcode='42501'; end if;
    update public.clinic_invitations x set status='expired' where x.clinic_id=cid and x.email=p_email and x.status='pending' and x.expires_at<=now();
    if exists(select 1 from public.clinic_invitations x where x.clinic_id=cid and x.email=p_email and x.status='pending') then
      raise exception 'Pending invitation already exists' using errcode='PT409';
    end if;
    insert into public.clinic_invitations(clinic_id,email,role,invited_by)
      values(cid,p_email,p_role,a.id) returning * into i;
  elsif p_action='cancel' then
    select * into i from public.clinic_invitations x where x.clinic_id=cid and x.id=p_invitation_id for update;
    if not found then return null; end if;
    if not public.m03_can_manage(a.id,cid,i.role) then raise exception 'Forbidden' using errcode='42501'; end if;
    if i.status<>'pending' then raise exception 'Invitation not pending' using errcode='PT409'; end if;
    update public.clinic_invitations x set status='revoked' where x.id=i.id returning * into i;
  elsif p_action='accept' then
    select * into i from public.clinic_invitations x where x.clinic_id=cid and x.id=p_invitation_id and x.email=a.email for update;
    if not found then return null; end if;
    select * into m from public.clinic_memberships x where x.clinic_id=cid and x.user_id=a.id for update;
    if i.status='accepted' and i.accepted_by=a.id and m.is_active and m.role=i.role then
      return jsonb_build_object('clinicId',cid,'role',m.role); -- safe retry
    end if;
    if i.status<>'pending' or i.expires_at<=now() then raise exception 'Invitation unavailable' using errcode='PT409'; end if;
    if not public.m03_can_manage(i.invited_by,cid,i.role) then raise exception 'Inviter no longer authorized' using errcode='42501'; end if;
    if m.is_active and m.role<>i.role and m.role<>'client' then
      raise exception 'Active role conflicts; revoke it before changing roles' using errcode='PT409';
    end if;
    insert into public.profiles(id) values(a.id) on conflict do nothing;
    -- A confirmed invitation can promote a client; never overwrite another active staff role.
    insert into public.clinic_memberships as x(clinic_id,user_id,role,is_active) values(cid,a.id,i.role,true)
      on conflict (clinic_id,user_id) do update set role=excluded.role,is_active=true;
    update public.clinic_invitations x set status='accepted',accepted_by=a.id,accepted_at=now() where x.id=i.id;
    return jsonb_build_object('clinicId',cid,'role',i.role);
  end if;
  return jsonb_build_object('id',i.id,'clinicId',i.clinic_id,'email',i.email,'role',i.role,'status',i.status,
    'createdAt',i.created_at,'expiresAt',i.expires_at);
end;
$$;
revoke all on function public.m03_invites(text,uuid,text,text,uuid) from public, anon, authenticated;
grant execute on function public.m03_invites(text,uuid,text,text,uuid) to authenticated;

-- Team management never returns unrelated users or customer records.
create function public.m03_team(p_action text,p_clinic_id uuid,p_user_id uuid default null) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare a record; m public.clinic_memberships%rowtype; result jsonb;
begin
  select * into a from public.m03_actor();
  if not found then raise exception 'Verified active account required' using errcode='42501'; end if;
  if p_action is null or p_action not in ('list','revoke') then raise exception 'Invalid action' using errcode='22023'; end if;
  perform 1 from public.clinics c where c.id=p_clinic_id and c.is_active for update;
  if not found then return null; end if;
  if not public.m03_can_manage(a.id,p_clinic_id,'team') then raise exception 'Forbidden' using errcode='42501'; end if;
  if p_action='list' then
    select coalesce(jsonb_agg(jsonb_build_object('userId',x.user_id,'role',x.role,'isActive',x.is_active,
      'email',u.email,'fullName',p.full_name) order by x.created_at,x.user_id),'[]'::jsonb) into result
    from public.clinic_memberships x join auth.users u on u.id=x.user_id
    join public.profiles p on p.id=x.user_id where x.clinic_id=p_clinic_id and x.role<>'client';
    return result;
  end if;
  select * into m from public.clinic_memberships x where x.clinic_id=p_clinic_id and x.user_id=p_user_id and x.role<>'client' for update;
  if not found then return null; end if;
  if not public.m03_can_manage(a.id,p_clinic_id,m.role) then raise exception 'Forbidden' using errcode='42501'; end if;
  update public.clinic_memberships x set is_active=false where x.clinic_id=p_clinic_id and x.user_id=p_user_id;
  -- Revoke pending invitations issued by or addressed to the member in this clinic.
  -- Reinstating their membership later must not revive their old invitations.
  update public.clinic_invitations x set status='revoked' where x.clinic_id=p_clinic_id and x.status='pending'
    and (x.invited_by=p_user_id or x.email=(select lower(btrim(u.email)) from auth.users u where u.id=p_user_id));
  return jsonb_build_object('clinicId',p_clinic_id,'userId',p_user_id,'isActive',false);
end;
$$;
revoke all on function public.m03_team(text,uuid,uuid) from public, anon, authenticated;
grant execute on function public.m03_team(text,uuid,uuid) to authenticated;

-- Public enrollment is opt-in for a verified account on a live, exact white-label hostname.
-- The authenticated RPC can itself be called with a known public hostname; that only
-- grants ordinary client membership, never any staff privilege.
create function public.m03_join_clinic(p_hostname text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare a record; cid uuid; m public.clinic_memberships%rowtype;
begin
  select * into a from public.m03_actor();
  if not found then raise exception 'Verified active account required' using errcode='42501'; end if;
  select d.clinic_id into cid from public.clinic_domains d where d.hostname=lower(btrim(p_hostname))
    and d.status='active' and d.verified_at is not null;
  if not found then return null; end if;
  perform 1 from public.clinics c where c.id=cid and c.is_active for update;
  if not found then return null; end if;
  -- Domain transitions also acquire the clinic lock; recheck after locking.
  if not exists(select 1 from public.clinic_domains d where d.clinic_id=cid and d.hostname=lower(btrim(p_hostname))
    and d.status='active' and d.verified_at is not null) then return null; end if;
  select * into m from public.clinic_memberships x where x.clinic_id=cid and x.user_id=a.id for update;
  if found then
    if not m.is_active then raise exception 'Membership disabled' using errcode='42501'; end if;
    return jsonb_build_object('clinicId',cid,'role',m.role);
  end if;
  insert into public.profiles(id) values(a.id) on conflict do nothing;
  insert into public.clinic_memberships(clinic_id,user_id,role) values(cid,a.id,'client');
  return jsonb_build_object('clinicId',cid,'role','client');
end;
$$;
revoke all on function public.m03_join_clinic(text) from public, anon, authenticated;
grant execute on function public.m03_join_clinic(text) to authenticated;

-- Keep the existing M02 projection unambiguous and restrict legacy global admins
-- to their original operator assignments. Do not infer privileges from new roles.
create or replace function public.m02_clinics(
  p_action text,
  p_id uuid default null,
  p_name text default null,
  p_address text default null,
  p_phone text default null,
  p_email text default null,
  p_deposit_amount numeric default null,
  p_review_minutes integer default null,
  p_payment_minutes integer default null
) returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  actor_id uuid := auth.uid();
  actor_role text;
  target_id uuid := p_id;
  payload jsonb;
begin
  -- All authorization uses the authenticated identity, never request fields.
  select u.raw_app_meta_data ->> 'role' into actor_role
    from auth.users u
    where u.id = actor_id and u.deleted_at is null
      and (u.banned_until is null or u.banned_until <= now())
      and not exists (select 1 from public.profiles p where p.id = u.id and not p.is_active);
  if actor_id is null or actor_role is null or actor_role not in ('admin', 'superadmin') then
    raise exception 'Forbidden' using errcode = '42501';
  end if;
  if p_action is null or p_action not in ('list', 'get', 'create', 'update', 'archive') then
    raise exception 'Invalid operation' using errcode = '22023';
  end if;
  if p_action in ('create', 'update', 'archive') and actor_role <> 'superadmin' then
    raise exception 'Forbidden' using errcode = '42501';
  end if;
  if p_action in ('get', 'update', 'archive') and target_id is null then
    raise exception 'Missing clinic id' using errcode = '22023';
  end if;

  if p_action in ('create', 'update') then
    -- Repeat validation here because authenticated users can call RPC directly.
    p_name := nullif(btrim(p_name), '');
    p_address := nullif(btrim(p_address), '');
    p_phone := nullif(btrim(p_phone), '');
    p_email := nullif(btrim(p_email), '');
    if p_name is null or char_length(p_name) > 200 or p_address is null or char_length(p_address) > 500
      or (p_phone is null and p_email is null) or char_length(p_phone) > 50 or char_length(p_email) > 254
      or (p_email is not null and p_email !~ '^[^[:space:]@]+@[^[:space:]@]+[.][^[:space:]@]+$')
      or (p_deposit_amount is not null and (p_deposit_amount < 0 or p_deposit_amount > 9999999999.99 or p_deposit_amount <> round(p_deposit_amount, 2)))
      or (p_review_minutes is not null and p_review_minutes <= 0)
      or (p_payment_minutes is not null and p_payment_minutes <= 0) then
      raise exception 'Invalid clinic data' using errcode = '22023';
    end if;
    if p_action = 'create' then
      insert into public.clinics(name, address, phone, email, deposit_amount, review_minutes, payment_minutes)
      values (p_name, p_address, p_phone, p_email, coalesce(p_deposit_amount, 0), coalesce(p_review_minutes, 30), coalesce(p_payment_minutes, 60))
      returning id into target_id;
    else
      update public.clinics c set name = p_name, address = p_address, phone = p_phone, email = p_email,
        deposit_amount = coalesce(p_deposit_amount, c.deposit_amount),
        review_minutes = coalesce(p_review_minutes, c.review_minutes),
        payment_minutes = coalesce(p_payment_minutes, c.payment_minutes)
      where c.id = target_id and c.is_active returning c.id into target_id;
      if not found then return null; end if;
    end if;
  elsif p_action = 'archive' then
    -- Future membership/appointment writers must acquire the same clinic lock.
    perform 1 from public.clinics c where c.id = target_id for update;
    if not found then return null; end if;
    if exists (select 1 from public.clinic_memberships m where m.clinic_id = target_id and m.is_active) then
      raise exception 'Clinic has an active membership' using errcode = 'PT409';
    end if;
    update public.clinics c set is_active = false where c.id = target_id;
    return jsonb_build_object('id', target_id);
  end if;

  -- Admins see only active clinics assigned to them. Superadmins see the active
  -- directory. No private auth account info or unassigned user IDs are exposed.
  select coalesce(jsonb_agg(jsonb_build_object(
    'id', c.id, 'name', c.name, 'address', c.address, 'phone', c.phone,
    'email', c.email, 'logoPath', c.logo_path, 'depositAmount', c.deposit_amount,
    'reviewMinutes', c.review_minutes, 'paymentMinutes', c.payment_minutes,
    'isActive', c.is_active, 'createdAt', c.created_at,
    'operatorId', m.user_id
  ) order by c.name, c.id), '[]'::jsonb) into payload
  from public.clinics c
  left join public.clinic_memberships m on m.clinic_id = c.id and m.is_active and m.role = 'operator'
  where c.is_active and (p_action = 'list' or c.id = target_id)
    and (actor_role = 'superadmin' or m.user_id = actor_id);
  if p_action = 'list' then return payload; end if;
  return payload -> 0;
end;
$$;

notify pgrst, 'reload schema';
commit;
