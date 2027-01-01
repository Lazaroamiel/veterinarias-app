-- M11: reconcile payment status from the provider without confusing a direct read
-- with delivery of a signed webhook. Both actions retain the original proof gate.
begin;
alter table public.payment_test_events add column if not exists last_webhook_at timestamptz;
create or replace function public.m11_test_projection(o public.payment_test_orders,r public.appointments,p_client boolean) returns jsonb
language sql stable security definer set search_path='' as $$
  select jsonb_build_object('id',o.id,'providerOrderId',o.provider_order_id,'amountCents',o.amount_cents,'feeCents',o.fee_cents,'expiresAt',o.expires_at,'status',
    case when count(*) filter(where e.status='review')>0
      or (r.status='cancelled' and count(*) filter(where e.status='approved')>0) then 'review'
      when count(*) filter(where e.status='approved')=1 then 'approved'
      when count(*) filter(where e.status='processing')>0 then 'processing'
      when count(*) filter(where e.status='expired')>0 or r.status<>'confirmed' or o.expires_at<=now() then 'expired'
      when o.provider_order_id is null then 'creating'
      else 'checkout' end,
    'url',case when p_client and r.status='confirmed' and o.expires_at>now()
      and count(*) filter(where e.status<>'created')=0 then o.checkout_url else null end)
  from public.payment_test_events e where e.order_id=o.id
$$;
revoke all on function public.m11_test_projection(public.payment_test_orders,public.appointments,boolean) from public,anon,authenticated;

create or replace function public.m11_test_event(p_clinic_id uuid,p_proof text,p_action text,
  p_order_id uuid default null,p_seller text default null,p_provider_order text default null,p_amount_cents bigint default null,
  p_fee_cents bigint default null,p_paid_cents bigint default null,p_currency text default null,p_status text default null,
  p_updated timestamptz default null) returns jsonb
language plpgsql security definer set search_path='' as $$
declare t public.payment_test_settings%rowtype; o public.payment_test_orders%rowtype;
begin
  if not public.m11_test_authorized(p_clinic_id,p_proof) then raise exception 'Pilot unavailable' using errcode='42501'; end if;
  if p_action='grant' then
    select * into t from public.payment_test_settings where clinic_id=p_clinic_id;
    if t.grant_expires is null or t.grant_expires<=now() then return null; end if;
    return jsonb_build_object('sellerId',t.seller_id,'sealedGrant',t.sealed_grant);
  end if;
  if p_action is null or p_action not in ('record','reconcile') or p_currency is distinct from 'ARS'
    or p_provider_order is null or p_provider_order !~ '^ORDTST[A-Z0-9]{26}$'
    or p_status is null or p_status not in ('created','processing','approved','expired','review')
    or p_paid_cents is null or p_paid_cents<0
    or p_updated is null or not isfinite(p_updated) or p_updated>now()+interval '10 minutes' then raise exception 'Invalid test event' using errcode='22023'; end if;
  select * into o from public.payment_test_orders where clinic_id=p_clinic_id and id=p_order_id for update;
  if not found then return null; end if;
  if p_amount_cents is distinct from o.amount_cents or p_fee_cents is distinct from o.fee_cents or p_seller is distinct from o.seller_id
    or (p_status='approved' and p_paid_cents is distinct from o.amount_cents)
    then raise exception 'Order amount/seller/commission mismatch' using errcode='PT409'; end if;
  -- The provider's verified ID must match the immutable checkout. A webhook
  -- arriving before publish is retried rather than losing the notification.
  if o.provider_order_id is distinct from p_provider_order then raise exception 'Provider order mismatch or checkout not published' using errcode='PT409'; end if;
  insert into public.payment_test_events(provider_order_id,order_id,status,provider_updated_at,last_webhook_at)
    values(p_provider_order,o.id,p_status,p_updated,case when p_action='record' then now() else null end)
    on conflict(provider_order_id) do update set
      status=case when payment_test_events.provider_updated_at<excluded.provider_updated_at then excluded.status else payment_test_events.status end,
      provider_updated_at=greatest(payment_test_events.provider_updated_at,excluded.provider_updated_at),
      last_webhook_at=coalesce(excluded.last_webhook_at,payment_test_events.last_webhook_at)
    where payment_test_events.order_id=excluded.order_id;
  return jsonb_build_object('recorded',true);
end $$;
revoke all on function public.m11_test_event(uuid,text,text,uuid,text,text,bigint,bigint,bigint,text,text,timestamptz) from public,anon,authenticated;
grant execute on function public.m11_test_event(uuid,text,text,uuid,text,text,bigint,bigint,bigint,text,text,timestamptz) to anon;
notify pgrst,'reload schema';
commit;
