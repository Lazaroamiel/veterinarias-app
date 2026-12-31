-- M10: stable, non-reassignable clinic portals on the central HTTPS origin.
-- Custom verified domains continue to work. No directory or implicit enrollment.
begin;
create function public.m10_slug(p_name text,p_id uuid) returns text
language sql immutable set search_path='' as $$
  select coalesce(nullif(btrim(left(btrim(regexp_replace(lower(coalesce(p_name,'')),'[^a-z0-9]+','-','g'),'-'),38),'-'),''),'veterinaria')
    || '-' || left(replace(p_id::text,'-',''),12)
$$;
revoke all on function public.m10_slug(text,uuid) from public,anon,authenticated;
alter table public.clinics add column portal_slug text;
update public.clinics set portal_slug=public.m10_slug(name,id);
alter table public.clinics alter column portal_slug set not null;
alter table public.clinics add constraint clinics_portal_slug_unique unique(portal_slug);
alter table public.clinics add constraint clinics_portal_slug_format check (
  char_length(portal_slug)<=64 and portal_slug ~ '^[a-z0-9]+(-[a-z0-9]+)*$');
create function public.m10_set_slug() returns trigger
language plpgsql security definer set search_path='' as $$
begin
  if tg_op='INSERT' then
    new.portal_slug:=public.m10_slug(new.name,new.id);
  elsif new.portal_slug is distinct from old.portal_slug then
    raise exception 'The clinic portal slug is immutable' using errcode='22023';
  end if;
  return new;
end $$;
revoke all on function public.m10_set_slug() from public,anon,authenticated;
create trigger m10_set_slug before insert or update of portal_slug on public.clinics for each row execute function public.m10_set_slug();

-- A route identifier uses a distinct namespace (portal:slug); it is never a DNS host.
-- The backend only sets it when the real request path uses /v/ on the central host.
create or replace function public.m09_host_clinic(p_hostname text) returns uuid
language sql stable security definer set search_path='' as $$
  select c.id from public.clinics c
  where c.is_active and (
    (left(p_hostname,7)='portal:' and c.portal_slug=substr(p_hostname,8))
    or (left(p_hostname,7)<>'portal:' and exists (
      select 1 from public.clinic_domains d where d.clinic_id=c.id and d.hostname=lower(btrim(p_hostname))
        and d.status='active' and d.verified_at is not null
    ))
  )
$$;
revoke all on function public.m09_host_clinic(text) from public,anon,authenticated;

create function public.m10_portal_branding(p_slug text) returns jsonb
language sql stable security definer set search_path='' as $$
  select jsonb_build_object('isWhiteLabel',true,'clinicId',c.id,'portalSlug',c.portal_slug,
    'displayName',coalesce(b.display_name,c.name),'logoUrl',b.logo_url,
    'faviconUrl',b.favicon_url,'primaryColor',b.primary_color,'secondaryColor',b.secondary_color)
  from public.clinics c left join public.clinic_branding b on b.clinic_id=c.id
  where c.portal_slug=p_slug and c.is_active
$$;
revoke all on function public.m10_portal_branding(text) from public,anon,authenticated;
grant execute on function public.m10_portal_branding(text) to anon,authenticated;
create or replace function public.m03_join_clinic(p_hostname text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare a record; cid uuid; m public.clinic_memberships%rowtype;
begin
  select * into a from public.m03_actor();
  if not found then raise exception 'Verified active account required' using errcode='42501'; end if;
  cid:=public.m09_host_clinic(p_hostname);
  if cid is null then return null; end if;
  perform 1 from public.clinics c where c.id=cid and c.is_active for update;
  if not found then return null; end if;
  -- Verify the scope again after the clinic lock (domain disable/suspension).
  if public.m09_host_clinic(p_hostname) is distinct from cid then return null; end if;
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
create or replace function public.m04_snapshot(p_id uuid, p_detail boolean) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare result jsonb;
begin
  select jsonb_build_object(
    'id',c.id,'portalSlug',c.portal_slug,'name',c.name,'address',c.address,'phone',c.phone,'email',c.email,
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
notify pgrst,'reload schema';
commit;
