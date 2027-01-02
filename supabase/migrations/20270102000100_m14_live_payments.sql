-- M14-A: controlled live Checkout Pro pilot, separate from M11. One real buyer, seller and order; ARS 1,000 ceiling.
begin;
create table public.payment_live_config (
  singleton boolean primary key default true check(singleton),
  clinic_id uuid not null references public.clinics(id) on delete restrict,
  buyer_id uuid not null references auth.users(id) on delete restrict,
  expected_seller text not null check(expected_seller ~ '^[0-9]{1,20}$'),
  proof_hash text not null check(proof_hash ~ '^[0-9a-f]{64}$'),
  fee_bps integer not null check(fee_bps between 0 and 3000)
);
create table public.payment_live_settings (
  clinic_id uuid primary key references public.clinics(id) on delete restrict,
  price_cents bigint check(price_cents between 100 and 100000),
  seller_id text unique check(seller_id ~ '^[0-9]{1,20}$'),
  sealed_grant text check(length(sealed_grant) between 40 and 16000 and sealed_grant ~ '^[A-Za-z0-9_-]+$'),
  grant_expires timestamptz,
  check ((seller_id is null and sealed_grant is null and grant_expires is null) or
         (seller_id is not null and sealed_grant is not null and grant_expires is not null))
);
create table public.payment_live_orders (
  id uuid primary key default gen_random_uuid(),
  appointment_id uuid not null unique references public.appointments(id) on delete restrict,
  clinic_id uuid not null unique references public.clinics(id) on delete restrict,
  seller_id text not null check(seller_id ~ '^[0-9]{1,20}$'),
  amount_cents bigint not null check(amount_cents between 100 and 100000),
  fee_cents bigint not null check(fee_cents between 0 and amount_cents),
  expires_at timestamptz not null,
  provider_order_id text unique check(provider_order_id ~ '^ORD(?!TST)[A-Z0-9]{26}$'),
  checkout_url text,
  created_at timestamptz not null default now(),
  check ((provider_order_id is null) = (checkout_url is null))
);
create table public.payment_live_events (
  provider_order_id text primary key check(provider_order_id ~ '^ORD(?!TST)[A-Z0-9]{26}$'),
  order_id uuid not null unique references public.payment_live_orders(id) on delete restrict,
  status text not null check(status in ('created','processing','approved','expired','review')),
  provider_updated_at timestamptz not null,
  last_webhook_at timestamptz
);
create index payment_live_events_order_idx on public.payment_live_events(order_id);
alter table public.payment_live_config enable row level security;
alter table public.payment_live_settings enable row level security;
alter table public.payment_live_orders enable row level security;
alter table public.payment_live_events enable row level security;
revoke all on public.payment_live_config,public.payment_live_settings,public.payment_live_orders,public.payment_live_events from public,anon,authenticated;

create function public.m14_live_authorized(p_clinic uuid,p_proof text) returns boolean
language sql stable security definer set search_path='' as $$
  select p_proof is not null and length(p_proof) between 40 and 128 and exists (
    select 1 from public.payment_live_config c where c.clinic_id=p_clinic
      and c.proof_hash=pg_catalog.encode(pg_catalog.sha256(pg_catalog.convert_to(p_proof,'UTF8')),'hex'))
$$;
revoke all on function public.m14_live_authorized(uuid,text) from public,anon,authenticated;

-- All entrypoints are proof-gated, even if a browser calls PostgREST directly.
create function public.m14_live_owner(p_clinic_id uuid,p_action text,p_proof text,
  p_price_cents bigint default null,p_seller text default null,p_sealed text default null,p_expires timestamptz default null) returns jsonb
language plpgsql security definer set search_path='' as $$
declare a record; t public.payment_live_settings%rowtype;
begin
  if not public.m14_live_authorized(p_clinic_id,p_proof) then raise exception 'Pilot unavailable' using errcode='42501'; end if;
  select * into a from public.m03_actor();
  if not found or public.m07_role(p_clinic_id,a.id) is distinct from 'owner' then raise exception 'Clinic owner required' using errcode='42501'; end if;
  perform 1 from public.clinics where id=p_clinic_id and is_active for update;
  if not found then raise exception 'Inactive clinic' using errcode='42501'; end if;
  if p_action='price' then
    if p_price_cents is null or p_price_cents not between 100 and 100000 then raise exception 'Invalid amount' using errcode='22023'; end if;
    insert into public.payment_live_settings(clinic_id,price_cents) values(p_clinic_id,p_price_cents)
      on conflict(clinic_id) do update set price_cents=excluded.price_cents;
  elsif p_action='connect' then
    if p_seller is distinct from (select expected_seller from public.payment_live_config where clinic_id=p_clinic_id) or p_seller is null or p_seller !~ '^[0-9]{1,20}$' or p_sealed is null or length(p_sealed) not between 40 and 16000
      or p_expires is null or not isfinite(p_expires) or p_expires<=now() then raise exception 'Invalid grant' using errcode='22023'; end if;
    -- Never rotate the clinic to another seller after an order exists.
    if exists(select 1 from public.payment_live_orders o where o.clinic_id=p_clinic_id and o.seller_id<>p_seller)
      then raise exception 'Seller cannot change while a pilot order exists' using errcode='PT409'; end if;
    insert into public.payment_live_settings(clinic_id,seller_id,sealed_grant,grant_expires)
      values(p_clinic_id,p_seller,p_sealed,p_expires)
      on conflict(clinic_id) do update set seller_id=excluded.seller_id,sealed_grant=excluded.sealed_grant,grant_expires=excluded.grant_expires;
  elsif p_action is distinct from 'status' then raise exception 'Invalid action' using errcode='22023';
  end if;
  select * into t from public.payment_live_settings where clinic_id=p_clinic_id;
  return jsonb_build_object('priceCents',t.price_cents,'connected',coalesce(t.grant_expires>now(),false),
    'feeBps',(select fee_bps from public.payment_live_config where clinic_id=p_clinic_id));
end $$;
revoke all on function public.m14_live_owner(uuid,text,text,bigint,text,text,timestamptz) from public,anon,authenticated;
grant execute on function public.m14_live_owner(uuid,text,text,bigint,text,text,timestamptz) to authenticated;

create function public.m14_live_projection(o public.payment_live_orders,r public.appointments,p_client boolean) returns jsonb
language sql stable security definer set search_path='' as $$
  select jsonb_build_object('id',o.id,'amountCents',o.amount_cents,'feeCents',o.fee_cents,'expiresAt',o.expires_at,'status',
    case when count(*) filter(where e.status='review')>0
      or (r.status='cancelled' and count(*) filter(where e.status='approved')>0) then 'review'
      when count(*) filter(where e.status='approved')=1 then 'approved'
      when count(*) filter(where e.status='processing')>0 then 'processing'
      when count(*) filter(where e.status='expired')>0 or r.status<>'confirmed' or o.expires_at<=now() then 'expired'
      when o.provider_order_id is null then 'creating'
      else 'checkout' end,
    'providerOrderId',o.provider_order_id,'url',case when p_client and r.status='confirmed' and o.expires_at>now()
      and count(*) filter(where e.status<>'created')=0 then o.checkout_url else null end)
  from public.payment_live_events e where e.order_id=o.id
$$;
revoke all on function public.m14_live_projection(public.payment_live_orders,public.appointments,boolean) from public,anon,authenticated;

create function public.m14_live_order(p_clinic_id uuid,p_appointment_id uuid,p_action text,p_proof text,
  p_order_id uuid default null,p_provider_order text default null,p_url text default null,p_expected_cents bigint default null) returns jsonb
language plpgsql security definer set search_path='' as $$
declare a record; role_name text; r public.appointments%rowtype; s public.appointment_slots%rowtype;
  t public.payment_live_settings%rowtype; o public.payment_live_orders%rowtype; fee integer; family boolean;
begin
  if not public.m14_live_authorized(p_clinic_id,p_proof) then raise exception 'Pilot unavailable' using errcode='42501'; end if;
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
revoke all on function public.m14_live_order(uuid,uuid,text,text,uuid,text,text,bigint) from public,anon,authenticated;
grant execute on function public.m14_live_order(uuid,uuid,text,text,uuid,text,text,bigint) to authenticated;

-- Only accessible via proof; the webhook must authenticate HMAC and GET the ORDERS resource.
-- The notification body itself cannot approve a payment. Sandbox order IDs are rejected.
create function public.m14_live_event(p_clinic_id uuid,p_proof text,p_action text,
  p_order_id uuid default null,p_seller text default null,p_provider_order text default null,p_amount_cents bigint default null,
  p_fee_cents bigint default null,p_paid_cents bigint default null,p_currency text default null,p_status text default null,
  p_updated timestamptz default null) returns jsonb
language plpgsql security definer set search_path='' as $$
declare t public.payment_live_settings%rowtype; o public.payment_live_orders%rowtype;
begin
  if not public.m14_live_authorized(p_clinic_id,p_proof) then raise exception 'Pilot unavailable' using errcode='42501'; end if;
  if p_action='grant' then
    select * into t from public.payment_live_settings where clinic_id=p_clinic_id;
    if t.grant_expires is null or t.grant_expires<=now() then return null; end if;
    return jsonb_build_object('sellerId',t.seller_id,'sealedGrant',t.sealed_grant);
  end if;
  if p_action not in ('record','reconcile') or p_action is null or p_currency is distinct from 'ARS'
    or p_provider_order is null or p_provider_order !~ '^ORD(?!TST)[A-Z0-9]{26}$'
    or p_status is null or p_status not in ('created','processing','approved','expired','review')
    or p_paid_cents is null or p_paid_cents<0
    or p_updated is null or not isfinite(p_updated) or p_updated>now()+interval '10 minutes' then raise exception 'Invalid live event' using errcode='22023'; end if;
  select * into o from public.payment_live_orders where clinic_id=p_clinic_id and id=p_order_id for update;
  if not found then return null; end if;
  if p_amount_cents is distinct from o.amount_cents or p_fee_cents is distinct from o.fee_cents or p_seller is distinct from o.seller_id
    or (p_status='approved' and p_paid_cents is distinct from o.amount_cents)
    then raise exception 'Order amount/seller/commission mismatch' using errcode='PT409'; end if;
  -- The provider's verified ID must match the immutable checkout. A webhook
  -- arriving before publish is retried rather than losing the notification.
  if o.provider_order_id is distinct from p_provider_order then raise exception 'Provider order mismatch or checkout not published' using errcode='PT409'; end if;
  insert into public.payment_live_events(provider_order_id,order_id,status,provider_updated_at) values(p_provider_order,o.id,p_status,p_updated)
    on conflict(provider_order_id) do update set status=excluded.status,provider_updated_at=excluded.provider_updated_at
    where payment_live_events.order_id=excluded.order_id and payment_live_events.provider_updated_at<excluded.provider_updated_at;
  if p_action='record' then update public.payment_live_events set last_webhook_at=now() where provider_order_id=p_provider_order and order_id=o.id; end if;
  return jsonb_build_object('recorded',true);
end $$;
revoke all on function public.m14_live_event(uuid,text,text,uuid,text,text,bigint,bigint,bigint,text,text,timestamptz) from public,anon,authenticated;
grant execute on function public.m14_live_event(uuid,text,text,uuid,text,text,bigint,bigint,bigint,text,text,timestamptz) to anon;
create function public.m14_live_guard_appointment() returns trigger
language plpgsql security definer set search_path='' as $$
begin
  if new.status='cancelled' and old.status is distinct from new.status and exists(
    select 1 from public.payment_live_orders o left join public.payment_live_events e on e.order_id=o.id
    where o.appointment_id=old.id and e.status is distinct from 'expired')
  then raise exception 'El turno tiene un cobro real pendiente o aprobado. Contactá al administrador para conciliarlo.' using errcode='PT409'; end if;
  return new;
end $$;
revoke all on function public.m14_live_guard_appointment() from public,anon,authenticated;
create trigger m14_live_guard_appointment before update of status on public.appointments
for each row execute function public.m14_live_guard_appointment();

create function public.m14_live_history(p_clinic_id uuid,p_proof text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare a record; data jsonb;
begin
  if not public.m14_live_authorized(p_clinic_id,p_proof) then raise exception 'Pilot unavailable' using errcode='42501'; end if;
  select * into a from public.m03_actor();
  if not found or public.m07_role(p_clinic_id,a.id) is distinct from 'owner' then raise exception 'Clinic owner required' using errcode='42501'; end if;
  select coalesce(jsonb_agg(jsonb_build_object('id',o.id,'appointmentId',o.appointment_id,'createdAt',o.created_at,
    'amountCents',o.amount_cents,'feeCents',o.fee_cents,'providerOrderId',o.provider_order_id,'providerStatus',e.status,
    'providerUpdatedAt',e.provider_updated_at,'lastWebhookAt',e.last_webhook_at,'status',public.m14_live_projection(o,r,false)->>'status')),'[]'::jsonb) into data
  from public.payment_live_orders o join public.appointments r on r.id=o.appointment_id left join public.payment_live_events e on e.order_id=o.id
  where o.clinic_id=p_clinic_id;
  return jsonb_build_object('orders',data,'hasMore',false);
end $$;
revoke all on function public.m14_live_history(uuid,text) from public,anon,authenticated;
grant execute on function public.m14_live_history(uuid,text) to authenticated;
-- Draft business plans. No subscriptions or automatic charges are enabled.
create table public.billing_plans (
  code text primary key check(code in ('essential','professional','premium')),
  name text not null check(length(btrim(name)) between 1 and 80),
  monthly_cents bigint check(monthly_cents between 100 and 100000000),
  consultation_fee_bps integer check(consultation_fee_bps between 0 and 3000),
  product_fee_bps integer check(product_fee_bps between 0 and 3000),
  features jsonb not null default '[]'::jsonb check(jsonb_typeof(features)='array'),
  updated_at timestamptz not null default now()
);
insert into public.billing_plans(code,name) values('essential','Esencial'),('professional','Profesional'),('premium','Premium');
alter table public.billing_plans enable row level security;
revoke all on public.billing_plans from public,anon,authenticated;
create function public.m14_billing_plans(p_action text,p_code text default null,p_name text default null,
  p_monthly_cents bigint default null,p_consultation_fee_bps integer default null,p_product_fee_bps integer default null,
  p_features jsonb default null) returns jsonb
language plpgsql security definer set search_path='' as $$
begin
  perform public.m04_superadmin();
  if p_action='update' then
    if p_code is null or p_code not in ('essential','professional','premium') or p_name is null or length(btrim(p_name)) not between 1 and 80
      or p_features is null or jsonb_typeof(p_features) is distinct from 'array'
      or length(p_features::text)>10000 then raise exception 'Invalid plan' using errcode='22023'; end if;
    if jsonb_array_length(p_features)>50 or exists(select 1 from jsonb_array_elements(p_features) f where jsonb_typeof(f)<>'string') then raise exception 'Invalid features' using errcode='22023'; end if;
    update public.billing_plans set name=btrim(p_name),monthly_cents=p_monthly_cents,
      consultation_fee_bps=p_consultation_fee_bps,product_fee_bps=p_product_fee_bps,features=p_features,updated_at=now()
      where code=p_code;
    if not found then raise exception 'Unknown plan' using errcode='22023'; end if;
  elsif p_action is distinct from 'list' then raise exception 'Invalid action' using errcode='22023'; end if;
  return jsonb_build_object('plans',(select jsonb_agg(jsonb_build_object('code',code,'name',name,'monthlyCents',monthly_cents,
    'consultationFeeBps',consultation_fee_bps,'productFeeBps',product_fee_bps,'features',features,'active',false)
    order by array_position(array['essential','professional','premium'],code)) from public.billing_plans));
end $$;
revoke all on function public.m14_billing_plans(text,text,text,bigint,integer,integer,jsonb) from public,anon,authenticated;
grant execute on function public.m14_billing_plans(text,text,text,bigint,integer,integer,jsonb) to authenticated;
notify pgrst,'reload schema';
commit;
