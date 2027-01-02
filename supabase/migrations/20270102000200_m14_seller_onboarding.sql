-- M14-B: real seller onboarding; no payments until buyer and seller are pinned.
begin;
alter table public.payment_live_config alter column expected_seller drop not null, alter column buyer_id drop not null;
create table public.payment_live_candidates (
  clinic_id uuid primary key references public.clinics(id) on delete restrict,
  revision uuid not null default gen_random_uuid(),
  seller_id text not null check(seller_id ~ '^[0-9]{1,20}$'),
  sealed_grant text not null check(length(sealed_grant) between 40 and 16000 and sealed_grant ~ '^[A-Za-z0-9_-]+$'),
  grant_expires timestamptz not null,
  created_at timestamptz not null default now()
);
alter table public.payment_live_candidates enable row level security;
revoke all on public.payment_live_candidates from public,anon,authenticated;

create function public.m14_live_onboarding(p_clinic_id uuid,p_action text,p_proof text,
  p_seller text default null,p_sealed text default null,p_expires timestamptz default null) returns jsonb
language plpgsql security definer set search_path='' as $$
declare a record; c public.payment_live_config%rowtype; t public.payment_live_candidates%rowtype;
begin
  if not public.m14_live_authorized(p_clinic_id,p_proof) then raise exception 'Pilot unavailable' using errcode='42501'; end if;
  select * into a from public.m03_actor();
  if not found or public.m07_role(p_clinic_id,a.id) is distinct from 'owner' then raise exception 'Clinic owner required' using errcode='42501'; end if;
  perform 1 from public.clinics where id=p_clinic_id and is_active for update;
  if not found then raise exception 'Inactive clinic' using errcode='42501'; end if;
  select * into c from public.payment_live_config where clinic_id=p_clinic_id for update;
  if p_action='stage' then
    if c.expected_seller is not null or c.buyer_id is not null or exists(select 1 from public.payment_live_orders where clinic_id=p_clinic_id)
      then raise exception 'Seller already approved or pilot active' using errcode='PT409'; end if;
    if p_seller is null or p_seller !~ '^[0-9]{1,20}$' or p_sealed is null or p_expires is null or not isfinite(p_expires) or p_expires<=now()
      then raise exception 'Invalid grant' using errcode='22023'; end if;
    insert into public.payment_live_candidates(clinic_id,seller_id,sealed_grant,grant_expires)
      values(p_clinic_id,p_seller,p_sealed,p_expires)
      on conflict(clinic_id) do update set revision=gen_random_uuid(),seller_id=excluded.seller_id,sealed_grant=excluded.sealed_grant,grant_expires=excluded.grant_expires,created_at=now();
  elsif p_action is distinct from 'status' then raise exception 'Invalid action' using errcode='22023'; end if;
  select * into t from public.payment_live_candidates where clinic_id=p_clinic_id;
  return jsonb_build_object('connected',false,'priceCents',null,'feeBps',c.fee_bps,'paymentEnabled',false,
    'approvalPending',coalesce(t.grant_expires>now(),false),'approved',c.expected_seller is not null,'sellerId',coalesce(c.expected_seller,t.seller_id));
end $$;
revoke all on function public.m14_live_onboarding(uuid,text,text,text,text,timestamptz) from public,anon,authenticated;
grant execute on function public.m14_live_onboarding(uuid,text,text,text,text,timestamptz) to authenticated;

create function public.m14_live_review(p_clinic_id uuid,p_action text,p_proof text,p_revision uuid default null,p_seller text default null) returns jsonb
language plpgsql security definer set search_path='' as $$
declare c public.payment_live_config%rowtype; t public.payment_live_candidates%rowtype;
begin
  perform public.m04_superadmin();
  if not public.m14_live_authorized(p_clinic_id,p_proof) then raise exception 'Pilot unavailable' using errcode='42501'; end if;
  perform 1 from public.clinics where id=p_clinic_id and is_active for update;
  if not found then raise exception 'Inactive clinic' using errcode='42501'; end if;
  select * into c from public.payment_live_config where clinic_id=p_clinic_id for update;
  select * into t from public.payment_live_candidates where clinic_id=p_clinic_id for update;
  if p_action='approve' then
    if c.expected_seller is not null or c.buyer_id is not null or t.revision is null or t.revision is distinct from p_revision
      or t.seller_id is distinct from p_seller or t.grant_expires<=now() or exists(select 1 from public.payment_live_orders where clinic_id=p_clinic_id)
      then raise exception 'Candidate changed or pilot active' using errcode='PT409'; end if;
    insert into public.payment_live_settings(clinic_id,seller_id,sealed_grant,grant_expires)
      values(p_clinic_id,t.seller_id,t.sealed_grant,t.grant_expires)
      on conflict(clinic_id) do update set seller_id=excluded.seller_id,sealed_grant=excluded.sealed_grant,grant_expires=excluded.grant_expires;
    update public.payment_live_config set expected_seller=t.seller_id where clinic_id=p_clinic_id returning * into c;
    delete from public.payment_live_candidates where clinic_id=p_clinic_id;
    t:=null;
  elsif p_action is distinct from 'status' then raise exception 'Invalid action' using errcode='22023'; end if;
  return jsonb_build_object('enabled',true,'clinicId',p_clinic_id,'revision',t.revision,'sellerId',coalesce(c.expected_seller,t.seller_id),
    'approvalPending',coalesce(t.grant_expires>now(),false),'approved',c.expected_seller is not null,'expiresAt',t.grant_expires,'paymentEnabled',false);
end $$;
revoke all on function public.m14_live_review(uuid,text,text,uuid,text) from public,anon,authenticated;
grant execute on function public.m14_live_review(uuid,text,text,uuid,text) to authenticated;

create or replace function public.m14_live_order(p_clinic_id uuid,p_appointment_id uuid,p_action text,p_proof text,
  p_order_id uuid default null,p_provider_order text default null,p_url text default null,p_expected_cents bigint default null) returns jsonb
language plpgsql security definer set search_path='' as $$
declare a record; role_name text; r public.appointments%rowtype; s public.appointment_slots%rowtype;
  t public.payment_live_settings%rowtype; o public.payment_live_orders%rowtype; fee integer; family boolean;
begin
  if not public.m14_live_authorized(p_clinic_id,p_proof) then raise exception 'Pilot unavailable' using errcode='42501'; end if;
  if not exists(select 1 from public.payment_live_config c join public.payment_live_settings live_settings on live_settings.clinic_id=c.clinic_id
      where c.clinic_id=p_clinic_id and c.buyer_id is not null and c.expected_seller=live_settings.seller_id)
    then raise exception 'Pilot not approved' using errcode='42501'; end if;
  select * into a from public.m03_actor();
  if not found then raise exception 'Verified actor required' using errcode='42501'; end if;
  perform 1 from public.clinics where id=p_clinic_id and is_active for update;
  if not found then raise exception 'Inactive clinic' using errcode='42501'; end if;
  role_name:=public.m07_role(p_clinic_id,a.id);
  if role_name is null then raise exception 'Active membership required' using errcode='42501'; end if;
  select * into r from public.appointments where id=p_appointment_id and clinic_id=p_clinic_id for update;
  if not found then return null; end if;
  select * into s from public.appointment_slots where id=r.slot_id;
  family:=role_name='client' and r.client_id=a.id and a.id=(select buyer_id from public.payment_live_config where clinic_id=p_clinic_id);
  if (role_name='client' and not family) or (role_name='veterinarian' and s.provider_id<>a.id) then return null; end if;
  select * into o from public.payment_live_orders where appointment_id=r.id and clinic_id=p_clinic_id;
  select * into t from public.payment_live_settings where clinic_id=p_clinic_id;
  if p_action='status' then
    if o.id is not null then return public.m14_live_projection(o,r,family); end if;
    return jsonb_build_object('status','unpaid','amountCents',t.price_cents,
      'available',family and not exists(select 1 from public.payment_live_orders where clinic_id=p_clinic_id) and r.status='confirmed' and s.starts_at>now()+interval '2 minutes' and t.price_cents is not null and coalesce(t.grant_expires>now(),false));
  end if;
  if not family then raise exception 'Appointment family required' using errcode='42501'; end if;
  if r.status<>'confirmed' or s.starts_at<=now() or s.withdrawn_at is not null or not public.m07_provider_active(p_clinic_id,s.provider_id)
    or not exists(select 1 from public.clinic_pets cp join public.pets p on p.id=cp.pet_id and p.is_active
      where cp.clinic_id=p_clinic_id and cp.pet_id=r.pet_id and cp.owner_id=a.id and cp.is_active)
    then raise exception 'Ineligible appointment' using errcode='PT409'; end if;
  if p_action='claim' then
    if o.id is not null then return public.m14_live_projection(o,r,true); end if;
    if exists(select 1 from public.payment_live_orders where clinic_id=p_clinic_id) or s.starts_at<=now()+interval '2 minutes' or t.price_cents is null or p_expected_cents is distinct from t.price_cents or t.grant_expires is null or t.grant_expires<=now() then raise exception 'Live seller/price missing' using errcode='PT409'; end if;
    select fee_bps into fee from public.payment_live_config where clinic_id=p_clinic_id;
    insert into public.payment_live_orders(appointment_id,clinic_id,seller_id,amount_cents,fee_cents,expires_at)
      values(r.id,p_clinic_id,t.seller_id,t.price_cents,(t.price_cents*fee+5000)/10000,least(s.starts_at,now()+interval '20 minutes')) returning * into o;
    -- Only the initial atomic claim exposes the encrypted grant to the trusted backend.
    return jsonb_build_object('claim',o.id,'amountCents',o.amount_cents,'feeCents',o.fee_cents,'expiresAt',o.expires_at,
      'sellerId',o.seller_id,'sealedGrant',t.sealed_grant);
  elsif p_action='publish' then
    if o.id is null or p_order_id is distinct from o.id or o.provider_order_id is not null or o.expires_at<=now() or
      p_provider_order is null or p_provider_order !~ '^ORD(?!TST)[A-Z0-9]{26}$' or p_url is null or length(p_url)>1500
      or p_url !~ '^https://(www[.])?mercadopago[.]com([.]ar)?/checkout/v1/redirect[?]'
      or position('order_id='||p_provider_order in p_url)=0 then
      raise exception 'Invalid checkout' using errcode='PT409'; end if;
    update public.payment_live_orders set provider_order_id=p_provider_order,checkout_url=p_url where id=o.id returning * into o;
    return public.m14_live_projection(o,r,true);
  end if;
  raise exception 'Invalid action' using errcode='22023';
end $$;

commit;
