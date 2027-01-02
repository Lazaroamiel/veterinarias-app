-- M14-C: administrative plan assignment and read-only financial quotes.
-- No recurring payment, provider call or production checkout is enabled here.
begin;
create table public.clinic_billing_assignments (
  clinic_id uuid primary key references public.clinics(id) on delete restrict,
  plan_code text not null references public.billing_plans(code) on delete restrict,
  revision uuid not null default gen_random_uuid(),
  assigned_by uuid not null references auth.users(id) on delete restrict,
  updated_at timestamptz not null default now()
);
alter table public.clinic_billing_assignments enable row level security;
revoke all on public.clinic_billing_assignments from public,anon,authenticated;

create function public.m14_clinic_billing(p_clinic_id uuid,p_action text,p_plan_code text default null,p_expected_revision uuid default null)
returns jsonb language plpgsql security definer set search_path='' as $$
declare actor uuid; a public.clinic_billing_assignments%rowtype; p public.billing_plans%rowtype;
begin
  actor:=public.m04_superadmin();
  perform 1 from public.clinics where id=p_clinic_id and is_active for update;
  if not found then return null; end if;
  select * into a from public.clinic_billing_assignments where clinic_id=p_clinic_id;
  if p_action='assign' then
    if p_plan_code is null or not exists(select 1 from public.billing_plans where code=p_plan_code)
      then raise exception 'Invalid plan' using errcode='22023'; end if;
    if a.revision is distinct from p_expected_revision then
      raise exception 'Assignment changed; reload' using errcode='PT409'; end if;
    if a.plan_code is distinct from p_plan_code then
      insert into public.clinic_billing_assignments(clinic_id,plan_code,assigned_by)
        values(p_clinic_id,p_plan_code,actor)
        on conflict(clinic_id) do update set plan_code=excluded.plan_code,assigned_by=excluded.assigned_by,
          revision=gen_random_uuid(),updated_at=now()
        returning * into a;
    end if;
  elsif p_action is distinct from 'status' then
    raise exception 'Invalid action' using errcode='22023';
  end if;
  select * into p from public.billing_plans where code=a.plan_code;
  return jsonb_build_object('clinicId',p_clinic_id,'planCode',a.plan_code,'revision',a.revision,
    'monthlyCents',p.monthly_cents,'consultationFeeBps',p.consultation_fee_bps,'productFeeBps',p.product_fee_bps,
    'subscriptionEnabled',false,'checkoutEnabled',false);
end $$;
revoke all on function public.m14_clinic_billing(uuid,text,text,uuid) from public,anon,authenticated;
grant execute on function public.m14_clinic_billing(uuid,text,text,uuid) to authenticated;

-- A quote uses the immutable M13 order total, never an amount from the browser.
-- It is informational only; final checkout must atomically snapshot the effective fee.
create function public.m14_store_payment_quote(p_hostname text,p_clinic_id uuid,p_order_id uuid)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare actor record; o public.store_orders%rowtype; p public.billing_plans%rowtype; fee bigint;
begin
  select * into actor from public.m03_actor();
  if not found or public.m07_role(p_clinic_id,actor.id) is null
    or public.m07_role(p_clinic_id,actor.id) not in ('owner','manager')
    or (p_hostname is not null and public.m09_host_clinic(p_hostname) is distinct from p_clinic_id)
    or not exists(select 1 from public.clinics where id=p_clinic_id and is_active)
    then raise exception 'Clinic management required' using errcode='42501'; end if;
  select * into o from public.store_orders where id=p_order_id and clinic_id=p_clinic_id;
  if not found then return null; end if;
  select b.* into p from public.clinic_billing_assignments a join public.billing_plans b on b.code=a.plan_code
    where a.clinic_id=p_clinic_id;
  if p.product_fee_bps is not null and o.status='pending' then
    fee:=(o.total_cents*p.product_fee_bps+5000)/10000;
  end if;
  return jsonb_build_object('orderId',o.id,'currency','ARS','amountCents',o.total_cents,
    'planCode',p.code,'feeBps',p.product_fee_bps,'feeCents',fee,
    'sellerGrossBeforeProviderFeesCents',case when fee is not null then o.total_cents-fee else null end,
    'quoteAvailable',fee is not null,'checkoutEnabled',false);
end $$;
revoke all on function public.m14_store_payment_quote(text,uuid,uuid) from public,anon,authenticated;
grant execute on function public.m14_store_payment_quote(text,uuid,uuid) to authenticated;
notify pgrst,'reload schema';
commit;
