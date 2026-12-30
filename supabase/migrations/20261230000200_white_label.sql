-- White label: exact verified hostnames and public presentation only.
-- No table grants to visitors or authenticated users. All writes require the
-- live platform superadmin role; a hostname never grants data access.
begin;

create table public.clinic_domains (
  hostname text primary key check (
    char_length(hostname) <= 253 and hostname = lower(hostname)
    and hostname ~ '^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?(\.[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?)*\.[a-z]([a-z0-9-]{0,61}[a-z0-9])?$'
    and hostname <> 'onrender.com' and hostname not like '%.onrender.com'
    and hostname not like '%.localhost'
  ),
  clinic_id uuid not null references public.clinics(id) on delete restrict,
  status text not null default 'pending' check (status in ('pending','active','disabled')),
  verified_at timestamptz,
  created_at timestamptz not null default now(),
  check ((status = 'active') = (verified_at is not null))
);
create index clinic_domains_clinic_idx on public.clinic_domains(clinic_id);

create table public.clinic_branding (
  clinic_id uuid primary key references public.clinics(id) on delete restrict,
  display_name text check (display_name is null or (btrim(display_name) <> '' and char_length(display_name) <= 100)),
  logo_url text check (logo_url is null or (char_length(logo_url) <= 2048 and logo_url ~ '^https://[a-zA-Z0-9.-]+(/[^[:space:]?#]*)?$')),
  favicon_url text check (favicon_url is null or (char_length(favicon_url) <= 2048 and favicon_url ~ '^https://[a-zA-Z0-9.-]+(/[^[:space:]?#]*)?$')),
  primary_color text check (primary_color is null or primary_color ~ '^#[0-9A-Fa-f]{6}$'),
  secondary_color text check (secondary_color is null or secondary_color ~ '^#[0-9A-Fa-f]{6}$'),
  updated_at timestamptz not null default now()
);
alter table public.clinic_domains enable row level security;
alter table public.clinic_branding enable row level security;
revoke all on table public.clinic_domains, public.clinic_branding from public, anon, authenticated;

-- Public, exact hostname lookup; only activated domains of active clinics.
-- The output is deliberately limited to publicly visible presentation data.
create function public.wl_resolve_branding(p_hostname text) returns jsonb
language sql stable security definer set search_path = ''
as $$
  select jsonb_build_object(
    'isWhiteLabel', true, 'clinicId', c.id, 'hostname', d.hostname,
    'displayName', coalesce(b.display_name, c.name), 'logoUrl', b.logo_url,
    'faviconUrl', b.favicon_url, 'primaryColor', b.primary_color, 'secondaryColor', b.secondary_color
  )
  from public.clinic_domains d join public.clinics c on c.id = d.clinic_id
  left join public.clinic_branding b on b.clinic_id = c.id
  where d.hostname = lower(btrim(p_hostname)) and d.status = 'active'
    and d.verified_at is not null and c.is_active;
$$;
revoke all on function public.wl_resolve_branding(text) from public, anon, authenticated;
grant execute on function public.wl_resolve_branding(text) to anon, authenticated;

create function public.wl_manage(
  p_action text, p_clinic_id uuid, p_hostname text default null,
  p_display_name text default null, p_logo_url text default null,
  p_favicon_url text default null, p_primary_color text default null,
  p_secondary_color text default null
) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  actor_id uuid := auth.uid();
  actor_role text;
  result jsonb;
  domain_row public.clinic_domains%rowtype;
begin
  select u.raw_app_meta_data ->> 'role' into actor_role from auth.users u
  where u.id = actor_id and u.deleted_at is null and (u.banned_until is null or u.banned_until <= now())
    and not exists (select 1 from public.profiles p where p.id = u.id and not p.is_active);
  if actor_id is null or actor_role is distinct from 'superadmin' then
    raise exception 'Forbidden' using errcode = '42501';
  end if;
  if p_action is null or p_action not in ('getBranding','saveBranding','listDomains','registerDomain','activateDomain','disableDomain') then
    raise exception 'Invalid action' using errcode = '22023';
  end if;
  -- Serialize changes with the existing clinic archive operation.
  perform 1 from public.clinics c where c.id = p_clinic_id and c.is_active for update;
  if not found then return null; end if;

  if p_action = 'saveBranding' then
    p_display_name := nullif(btrim(p_display_name), '');
    p_logo_url := nullif(btrim(p_logo_url), '');
    p_favicon_url := nullif(btrim(p_favicon_url), '');
    p_primary_color := nullif(btrim(p_primary_color), '');
    p_secondary_color := nullif(btrim(p_secondary_color), '');
    if char_length(p_display_name) > 100 or char_length(p_logo_url) > 2048 or char_length(p_favicon_url) > 2048
      or (p_logo_url is not null and p_logo_url !~ '^https://[a-zA-Z0-9.-]+(/[^[:space:]?#]*)?$')
      or (p_favicon_url is not null and p_favicon_url !~ '^https://[a-zA-Z0-9.-]+(/[^[:space:]?#]*)?$')
      or (p_primary_color is not null and p_primary_color !~ '^#[0-9A-Fa-f]{6}$')
      or (p_secondary_color is not null and p_secondary_color !~ '^#[0-9A-Fa-f]{6}$') then
      raise exception 'Invalid branding' using errcode = '22023';
    end if;
    insert into public.clinic_branding(clinic_id,display_name,logo_url,favicon_url,primary_color,secondary_color)
    values(p_clinic_id,p_display_name,p_logo_url,p_favicon_url,p_primary_color,p_secondary_color)
    on conflict (clinic_id) do update set display_name=excluded.display_name, logo_url=excluded.logo_url,
      favicon_url=excluded.favicon_url, primary_color=excluded.primary_color, secondary_color=excluded.secondary_color, updated_at=now();
  end if;
  if p_action in ('getBranding','saveBranding') then
    select jsonb_build_object('clinicId',c.id,'displayName',coalesce(b.display_name,c.name),
      'logoUrl',b.logo_url,'faviconUrl',b.favicon_url,'primaryColor',b.primary_color,'secondaryColor',b.secondary_color)
    into result from public.clinics c left join public.clinic_branding b on b.clinic_id=c.id where c.id=p_clinic_id;
    return result;
  end if;
  if p_action = 'listDomains' then
    select coalesce(jsonb_agg(jsonb_build_object('hostname',d.hostname,'clinicId',d.clinic_id,'status',d.status,
      'verifiedAt',d.verified_at,'createdAt',d.created_at) order by d.hostname),'[]'::jsonb) into result
    from public.clinic_domains d where d.clinic_id=p_clinic_id;
    return result;
  end if;
  p_hostname := lower(btrim(p_hostname));
  if p_hostname is null or char_length(p_hostname) > 253
    or p_hostname !~ '^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?(\.[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?)*\.[a-z]([a-z0-9-]{0,61}[a-z0-9])?$'
    or p_hostname = 'onrender.com' or p_hostname like '%.onrender.com' or p_hostname like '%.localhost' then
    raise exception 'Invalid hostname' using errcode = '22023';
  end if;
  if p_action = 'registerDomain' then
    insert into public.clinic_domains as d (hostname,clinic_id) values(p_hostname,p_clinic_id)
    on conflict (hostname) do update set status=case when d.status='disabled' then 'pending' else d.status end
    where d.clinic_id=p_clinic_id returning * into domain_row;
    if not found then raise exception 'Hostname already assigned' using errcode = 'PT409'; end if;
  elsif p_action = 'activateDomain' then
    -- This is a manual confirmation by the platform superadmin, AFTER Render
    -- reports this exact domain verified and TLS issued. It is not a DNS probe.
    select * into domain_row from public.clinic_domains d where d.hostname=p_hostname and d.clinic_id=p_clinic_id for update;
    if not found then return null; end if;
    if domain_row.status='disabled' then raise exception 'Register disabled domain before activation' using errcode='PT409'; end if;
    update public.clinic_domains d set status='active',verified_at=coalesce(d.verified_at,now())
      where d.hostname=p_hostname and d.clinic_id=p_clinic_id returning * into domain_row;
  elsif p_action = 'disableDomain' then
    update public.clinic_domains d set status='disabled',verified_at=null
      where d.hostname=p_hostname and d.clinic_id=p_clinic_id returning * into domain_row;
    if not found then return null; end if;
  end if;
  return jsonb_build_object('hostname',domain_row.hostname,'clinicId',domain_row.clinic_id,'status',domain_row.status,
    'verifiedAt',domain_row.verified_at,'createdAt',domain_row.created_at);
end;
$$;
revoke all on function public.wl_manage(text,uuid,text,text,text,text,text,text) from public, anon, authenticated;
grant execute on function public.wl_manage(text,uuid,text,text,text,text,text,text) to authenticated;
notify pgrst, 'reload schema';
commit;
