-- M02: expose a narrowly authorized CRUD through Supabase RPC. Browser roles
-- still have no direct grants on the tables. This function checks the live
-- auth.users app_metadata, not editable user_metadata or a stale role claim.
begin;

create function public.m02_clinics(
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
      raise exception 'Clinic has an active operator' using errcode = 'PT409';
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
  left join public.clinic_memberships m on m.clinic_id = c.id and m.is_active
  where c.is_active and (p_action = 'list' or c.id = target_id)
    and (actor_role = 'superadmin' or m.user_id = actor_id);
  if p_action = 'list' then return payload; end if;
  return payload -> 0;
end;
$$;

revoke all on function public.m02_clinics(text,uuid,text,text,text,text,numeric,integer,integer) from public, anon, authenticated;
grant execute on function public.m02_clinics(text,uuid,text,text,text,text,numeric,integer,integer) to authenticated;
notify pgrst, 'reload schema';
commit;
