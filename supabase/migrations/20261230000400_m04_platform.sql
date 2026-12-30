-- M04: central directory, transactional provisioning and non-destructive lifecycle.
-- No direct table privileges. Existing M02, WL and M03 contracts are preserved.
begin;

create table public.platform_clinic_events (
  id uuid primary key default gen_random_uuid(),
  clinic_id uuid not null references public.clinics(id) on delete restrict,
  actor_id uuid not null,
  action text not null check (action in ('provisioned','suspended','reactivated')),
  reason text check (reason is null or (btrim(reason) <> '' and char_length(reason) <= 500)),
  created_at timestamptz not null default now()
);
create index platform_clinic_events_clinic_idx on public.platform_clinic_events(clinic_id, created_at desc);
create table public.platform_provision_requests (
  actor_id uuid not null,
  request_id uuid not null,
  payload_hash bytea not null,
  clinic_id uuid not null references public.clinics(id) on delete restrict,
  created_at timestamptz not null default now(),
  primary key (actor_id, request_id)
);
alter table public.platform_clinic_events enable row level security;
alter table public.platform_provision_requests enable row level security;
revoke all on public.platform_clinic_events, public.platform_provision_requests from public, anon, authenticated;

create function public.m04_superadmin() returns uuid
language plpgsql stable security definer set search_path = '' as $$
declare actor uuid;
begin
  select a.id into actor from public.m03_actor() a where a.is_superadmin;
  if actor is null then raise exception 'Verified superadmin required' using errcode='42501'; end if;
  return actor;
end;
$$;
revoke all on function public.m04_superadmin() from public, anon, authenticated;

-- Internal snapshot: only called AFTER verifying platform-level authorization.
-- Summary does not return private emails of owners or individual client records.
create function public.m04_snapshot(p_id uuid, p_detail boolean) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare result jsonb;
begin
  select jsonb_build_object(
    'id',c.id,'name',c.name,'address',c.address,'phone',c.phone,'email',c.email,
    'isActive',c.is_active,'createdAt',c.created_at,
    'depositAmount',c.deposit_amount,'reviewMinutes',c.review_minutes,'paymentMinutes',c.payment_minutes,
    'displayName',coalesce(b.display_name,c.name),'logoUrl',b.logo_url,
    'ownerCount',(select count(*) from public.clinic_memberships m join auth.users u on u.id=m.user_id
      join public.profiles p on p.id=m.user_id
      where m.clinic_id=c.id and m.role='owner' and m.is_active and p.is_active
        and u.deleted_at is null and u.email_confirmed_at is not null and (u.banned_until is null or u.banned_until<=now())),
    'pendingOwnerCount',(select count(*) from public.clinic_invitations i
      where i.clinic_id=c.id and i.role='owner' and i.status='pending' and i.expires_at>now()
        and public.m03_can_manage(i.invited_by,c.id,i.role)),
    'staffCount',(select count(*) from public.clinic_memberships m where m.clinic_id=c.id and m.is_active and m.role<>'client'),
    'clientCount',(select count(*) from public.clinic_memberships m where m.clinic_id=c.id and m.is_active and m.role='client'),
    'activeDomainCount',(select count(*) from public.clinic_domains d where d.clinic_id=c.id and d.status='active'),
    'pendingDomainCount',(select count(*) from public.clinic_domains d where d.clinic_id=c.id and d.status='pending')
  ) into result
  from public.clinics c left join public.clinic_branding b on b.clinic_id=c.id where c.id=p_id;
  if result is null or not p_detail then return result; end if;
  return result || jsonb_build_object(
    'branding',(select jsonb_build_object('displayName',coalesce(b.display_name,c.name),'logoUrl',b.logo_url,
      'faviconUrl',b.favicon_url,'primaryColor',b.primary_color,'secondaryColor',b.secondary_color)
      from public.clinics c left join public.clinic_branding b on b.clinic_id=c.id where c.id=p_id),
    'owners',(select coalesce(jsonb_agg(jsonb_build_object('userId',m.user_id,'email',u.email,'fullName',p.full_name,
      'isActive',m.is_active and p.is_active and u.deleted_at is null and u.email_confirmed_at is not null
        and (u.banned_until is null or u.banned_until<=now())) order by m.created_at,m.user_id),'[]'::jsonb)
      from public.clinic_memberships m join auth.users u on u.id=m.user_id join public.profiles p on p.id=m.user_id
      where m.clinic_id=p_id and m.role='owner'),
    'ownerInvitations',(select coalesce(jsonb_agg(jsonb_build_object('id',i.id,'email',i.email,
      'status',case when i.status='pending' and i.expires_at<=now() then 'expired'
        when i.status='pending' and not public.m03_can_manage(i.invited_by,i.clinic_id,i.role) then 'unavailable'
        else i.status end,'expiresAt',i.expires_at,'createdAt',i.created_at) order by i.created_at desc,i.id),'[]'::jsonb)
      from public.clinic_invitations i where i.clinic_id=p_id and i.role='owner'),
    'domains',(select coalesce(jsonb_agg(jsonb_build_object('hostname',d.hostname,'status',d.status,
      'verifiedAt',d.verified_at,'createdAt',d.created_at) order by d.hostname),'[]'::jsonb)
      from public.clinic_domains d where d.clinic_id=p_id),
    'events',(select coalesce(jsonb_agg(jsonb_build_object('action',e.action,'actorId',e.actor_id,
      'reason',e.reason,'createdAt',e.created_at) order by e.created_at desc,e.id desc),'[]'::jsonb)
      from (select * from public.platform_clinic_events x where x.clinic_id=p_id order by x.created_at desc,x.id desc limit 25) e)
  );
end;
$$;
revoke all on function public.m04_snapshot(uuid,boolean) from public, anon, authenticated;

create function public.m04_platform_overview(p_clinic_id uuid default null,p_status text default 'all',
  p_query text default null,p_limit integer default 25,p_offset integer default 0) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare result jsonb;
begin
  perform public.m04_superadmin();
  if p_clinic_id is not null then return public.m04_snapshot(p_clinic_id,true); end if;
  p_query := nullif(lower(btrim(p_query)), '');
  if p_status is null or p_status not in ('all','active','inactive') or char_length(p_query)>200
    or p_limit is null or p_limit not between 1 and 100 or p_offset is null or p_offset<0 then
    raise exception 'Invalid directory filters' using errcode='22023';
  end if;
  with matched as (
    select c.id,c.name from public.clinics c left join public.clinic_branding b on b.clinic_id=c.id
    where (p_status='all' or c.is_active=(p_status='active'))
      and (p_query is null or strpos(lower(c.name),p_query)>0 or strpos(lower(coalesce(b.display_name,'')),p_query)>0
        or exists(select 1 from public.clinic_domains d where d.clinic_id=c.id and strpos(d.hostname,p_query)>0))
  ), page as (select * from matched order by lower(name),id limit p_limit offset p_offset)
  select jsonb_build_object('total',(select count(*) from matched),'limit',p_limit,'offset',p_offset,
    'items',coalesce(jsonb_agg(public.m04_snapshot(page.id,false) order by lower(page.name),page.id),'[]'::jsonb))
    into result from page;
  return result;
end;
$$;
revoke all on function public.m04_platform_overview(uuid,text,text,integer,integer) from public, anon, authenticated;
grant execute on function public.m04_platform_overview(uuid,text,text,integer,integer) to authenticated;

create function public.m04_provision_clinic(p_request_id uuid,p_clinic jsonb,p_owner_email text,
    p_hostname text default null,p_branding jsonb default null) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare actor uuid; cid uuid; saved public.platform_provision_requests%rowtype; fingerprint bytea;
begin
  actor := public.m04_superadmin();
  p_owner_email := lower(btrim(p_owner_email));
  p_hostname := nullif(lower(btrim(p_hostname)),'');
  if p_request_id is null or p_request_id='00000000-0000-0000-0000-000000000000'::uuid
    or jsonb_typeof(p_clinic) is distinct from 'object'
    or (p_branding is not null and jsonb_typeof(p_branding) is distinct from 'object')
    or p_owner_email is null or char_length(p_owner_email)>254
    or p_owner_email !~ '^[^[:space:]@]+@[^[:space:]@]+[.][^[:space:]@]+$' then
    raise exception 'Invalid provisioning request' using errcode='22023';
  end if;
  -- Serialize retries of the same request by the same actor. No secret keys or passwords.
  fingerprint := sha256(convert_to(jsonb_build_array(p_clinic,p_owner_email,p_hostname,p_branding)::text,'UTF8'));
  perform pg_advisory_xact_lock(hashtextextended(actor::text || ':' || p_request_id::text,0));
  select * into saved from public.platform_provision_requests r where r.actor_id=actor and r.request_id=p_request_id;
  if found then
    if saved.payload_hash<>fingerprint then raise exception 'Request ID already used for different data' using errcode='PT409'; end if;
    return public.m04_snapshot(saved.clinic_id,true);
  end if;
  -- Existing RPCs repeat validation; all changes succeed or roll back together.
  cid := (public.m02_clinics('create',null,p_clinic->>'name',p_clinic->>'address',
    p_clinic->>'phone',p_clinic->>'email',(p_clinic->>'depositAmount')::numeric,
    (p_clinic->>'reviewMinutes')::integer,(p_clinic->>'paymentMinutes')::integer)->>'id')::uuid;
  if p_branding is not null then
    perform public.wl_manage('saveBranding',cid,null,p_branding->>'displayName',p_branding->>'logoUrl',
      p_branding->>'faviconUrl',p_branding->>'primaryColor',p_branding->>'secondaryColor');
  end if;
  -- A domain is only reserved as pending. The platform must verify DNS and TLS in Render.
  if p_hostname is not null then perform public.wl_manage('registerDomain',cid,p_hostname); end if;
  perform public.m03_invites('create',cid,p_owner_email,'owner');
  insert into public.platform_provision_requests(actor_id,request_id,payload_hash,clinic_id)
    values(actor,p_request_id,fingerprint,cid);
  insert into public.platform_clinic_events(clinic_id,actor_id,action) values(cid,actor,'provisioned');
  return public.m04_snapshot(cid,true);
end;
$$;
revoke all on function public.m04_provision_clinic(uuid,jsonb,text,text,jsonb) from public, anon, authenticated;
grant execute on function public.m04_provision_clinic(uuid,jsonb,text,text,jsonb) to authenticated;

create function public.m04_set_clinic_status(p_clinic_id uuid,p_is_active boolean,p_reason text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare actor uuid; current_active boolean;
begin
  actor := public.m04_superadmin();
  p_reason := nullif(btrim(p_reason),'');
  if p_clinic_id is null or p_is_active is null or p_reason is null or char_length(p_reason)>500 then
    raise exception 'Missing status or reason' using errcode='22023';
  end if;
  select c.is_active into current_active from public.clinics c where c.id=p_clinic_id for update;
  if not found then return null; end if;
  if current_active=p_is_active then return public.m04_snapshot(p_clinic_id,true); end if;
  update public.clinics c set is_active=p_is_active where c.id=p_clinic_id;
  if not p_is_active then
    -- No membership is deleted or reactivated. Existing grants are blocked by clinic activity.
    -- Require a fresh invitation and domain verification before restoring these flows.
    update public.clinic_invitations i set status='revoked' where i.clinic_id=p_clinic_id and i.status='pending';
    update public.clinic_domains d set status='pending',verified_at=null where d.clinic_id=p_clinic_id and d.status='active';
  end if;
  insert into public.platform_clinic_events(clinic_id,actor_id,action,reason)
    values(p_clinic_id,actor,case when p_is_active then 'reactivated' else 'suspended' end,p_reason);
  return public.m04_snapshot(p_clinic_id,true);
end;
$$;
revoke all on function public.m04_set_clinic_status(uuid,boolean,text) from public, anon, authenticated;
grant execute on function public.m04_set_clinic_status(uuid,boolean,text) to authenticated;
notify pgrst, 'reload schema';
commit;
