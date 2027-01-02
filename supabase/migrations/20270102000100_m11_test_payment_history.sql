-- M11-B: read-only history of the single sandbox clinic. No credentials or clinical data.
begin;
create function public.m11_test_history(p_clinic_id uuid,p_proof text) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare a record; result jsonb;
begin
  if not public.m11_test_authorized(p_clinic_id,p_proof) then
    raise exception 'Pilot unavailable' using errcode='42501';
  end if;
  select * into a from public.m03_actor();
  if not found or public.m07_role(p_clinic_id,a.id) is distinct from 'owner'
    or not exists(select 1 from public.clinics c where c.id=p_clinic_id and c.is_active) then
    raise exception 'Clinic owner required' using errcode='42501';
  end if;
  with recent as (
    select o.id,o.appointment_id,o.created_at,o.amount_cents,o.fee_cents,o.provider_order_id,
      public.m11_test_projection(o,r,false)->>'status' as status,
      e.status as provider_status,e.provider_updated_at,e.last_webhook_at
    from public.payment_test_orders o
    join public.appointments r on r.id=o.appointment_id and r.clinic_id=o.clinic_id
    left join public.payment_test_events e on e.order_id=o.id and e.provider_order_id=o.provider_order_id
    where o.clinic_id=p_clinic_id
    order by o.created_at desc,o.id desc limit 51
  ), numbered as (
    select *,row_number() over(order by created_at desc,id desc) as rn from recent
  )
  select jsonb_build_object('orders',coalesce(jsonb_agg(jsonb_build_object(
    'id',id,'appointmentId',appointment_id,'createdAt',created_at,'amountCents',amount_cents,
    'feeCents',fee_cents,'status',status,'providerOrderId',provider_order_id,
    'providerStatus',provider_status,'providerUpdatedAt',provider_updated_at,'lastWebhookAt',last_webhook_at
  ) order by rn) filter(where rn<=50),'[]'::jsonb),'hasMore',count(*)>50)
  into result from numbered;
  return result;
end $$;
revoke all on function public.m11_test_history(uuid,text) from public,anon,authenticated;
grant execute on function public.m11_test_history(uuid,text) to authenticated;
notify pgrst,'reload schema';
commit;
