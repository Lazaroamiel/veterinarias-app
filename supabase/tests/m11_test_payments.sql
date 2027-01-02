-- All data is disposable. No provider/network calls.
begin;
do $$
declare family uuid:=gen_random_uuid(); other_family uuid:=gen_random_uuid(); vet uuid:=gen_random_uuid();
  c1 uuid; c2 uuid; slug text; pet uuid; slot uuid; appt uuid; order_id uuid; j jsonb;
  proof text:=repeat('x',48); start_at timestamptz:=date_trunc('hour',now())+interval '2 days';
  provider_id text:='ORDTST01KS5AJ6HTK2HRQ3XJ3C2JCKP9';
  other_provider text:='ORDTST01KS5AJ6HTK2HRQ3XJ3C2JCKP8';
  pay_url text:='https://www.mercadopago.com.ar/checkout/v1/redirect?order_id='||provider_id;
begin
  if has_table_privilege('authenticated','public.payment_test_orders','SELECT') or has_table_privilege('anon','public.payment_test_settings','SELECT')
    or has_function_privilege('anon','public.m11_test_order(uuid,uuid,text,text,uuid,text,text,bigint)','EXECUTE') then raise exception 'Unsafe grants'; end if;
  insert into auth.users(id,aud,role,email,email_confirmed_at,raw_app_meta_data,raw_user_meta_data,created_at,updated_at)
    select x,'authenticated','authenticated',x::text||'@example.invalid',now(),'{}'::jsonb,'{}'::jsonb,now(),now() from unnest(array[family,other_family,vet]) x;
  insert into public.profiles(id,full_name) select x,'Test '||x::text from unnest(array[family,other_family,vet]) x on conflict do nothing;
  insert into public.clinics(name,address,phone) values('MP test clinic','QA','123') returning id,portal_slug into c1,slug;
  insert into public.clinics(name,address,phone) values('MP other clinic','QA','456') returning id into c2;
  insert into public.clinic_memberships(clinic_id,user_id,role) values(c1,vet,'owner'),(c1,family,'client'),(c1,other_family,'client'),(c2,family,'client');
  perform set_config('request.jwt.claim.sub',vet::text,true);
  begin perform public.m11_test_owner(c1,'status',proof); raise exception 'Pilot open without config'; exception when insufficient_privilege then null; end;
  insert into public.payment_test_config(clinic_id,proof_hash,fee_bps) values(c1,encode(sha256(convert_to(proof,'UTF8')),'hex'),500);
  begin perform public.m11_test_owner(c1,'status','bad'); raise exception 'Missing proof isolation'; exception when insufficient_privilege then null; end;
  begin perform public.m11_test_owner(c2,'status',proof); raise exception 'Cross-clinic isolation'; exception when insufficient_privilege then null; end;
  if has_function_privilege('anon','public.m11_test_history(uuid,text)','EXECUTE') then raise exception 'Anonymous history grant'; end if;
  begin perform public.m11_test_history(c2,proof); raise exception 'History cross-clinic'; exception when insufficient_privilege then null; end;
  begin perform public.m11_test_history(c1,'bad'); raise exception 'History missing proof'; exception when insufficient_privilege then null; end;
  j:=public.m11_test_history(c1,proof);
  if j->'orders' is distinct from '[]'::jsonb or j->>'hasMore' is distinct from 'false' then raise exception 'Empty history'; end if;
  perform public.m11_test_owner(c1,'price',proof,2000000);
  j:=public.m11_test_owner(c1,'connect',proof,p_seller=>'12345',p_sealed=>repeat('z',80),p_expires=>now()+interval '1 day');
  if j?'sealedGrant' or j->>'connected' is distinct from 'true' then raise exception 'Grant exposed or not saved'; end if;
  perform public.m07_publish(c1,vet,start_at,30,1,'virtual');
  select id into slot from public.appointment_slots where clinic_id=c1;
  perform set_config('request.jwt.claim.sub',family::text,true);
  begin perform public.m11_test_history(c1,proof); raise exception 'Family sees clinic history'; exception when insufficient_privilege then null; end;
  begin perform public.m11_test_owner(c1,'price',proof,999); raise exception 'Client changes amount'; exception when insufficient_privilege then null; end;
  pet:=(public.m09_pets('portal:'||slug,'create',null,'Test','Perro',null,3,'years',false)->>'id')::uuid;
  appt:=(public.m07_reserve(c1,slot,pet)->>'id')::uuid;
  begin perform public.m11_test_order(c1,appt,'claim',proof,p_expected_cents=>2000000); raise exception 'Pending appointment payable'; exception when sqlstate 'PT409' then null; end;
  perform set_config('request.jwt.claim.sub',vet::text,true);
  perform public.m07_transition(c1,appt,'confirm');
  perform set_config('request.jwt.claim.sub',other_family::text,true);
  if public.m11_test_order(c1,appt,'status',proof) is not null then raise exception 'Other family sees order'; end if;
  perform set_config('request.jwt.claim.sub',family::text,true);
  begin perform public.m11_test_order(c1,appt,'claim',proof,p_expected_cents=>100); raise exception 'Amount tampering'; exception when sqlstate 'PT409' then null; end;
  j:=public.m11_test_order(c1,appt,'claim',proof,p_expected_cents=>2000000);order_id:=(j->>'claim')::uuid;
  if order_id is null or j->>'amountCents' is distinct from '2000000' or j->>'feeCents' is distinct from '100000' then raise exception 'Quote and commission'; end if;
  j:=public.m11_test_order(c1,appt,'claim',proof,p_expected_cents=>2000000);
  if j?'sealedGrant' or j?'claim' or j->>'status' is distinct from 'creating' then raise exception 'Duplicate checkout claim'; end if;
  j:=public.m11_test_order(c1,appt,'publish',proof,order_id,provider_id,pay_url);
  if j->>'status' is distinct from 'checkout' or j->>'url' is distinct from pay_url then raise exception 'Checkout publish failed'; end if;
  perform set_config('request.jwt.claim.sub',vet::text,true);
  j:=public.m11_test_order(c1,appt,'status',proof);
  if j->>'url' is not null then raise exception 'Checkout exposed to staff'; end if;
  j:=public.m11_test_history(c1,proof);
  if jsonb_array_length(j->'orders')<>1 or j#>>'{orders,0,id}' is distinct from order_id::text
    or j#>>'{orders,0,status}' is distinct from 'checkout' or j#>>'{orders,0,feeCents}' is distinct from '100000'
    or j#>>'{orders,0,providerOrderId}' is distinct from provider_id
    or j#>>'{orders,0,lastWebhookAt}' is not null or j->'orders'->0 ?| array['sealedGrant','sellerId','url','checkoutUrl','clientName','petName']
    then raise exception 'History projection or credential leak'; end if;
  perform public.m11_test_owner(c1,'price',proof,3000000);
  begin perform public.m11_test_owner(c1,'connect',proof,p_seller=>'99999',p_sealed=>repeat('z',80),p_expires=>now()+interval '1 day'); raise exception 'Seller rotated after order'; exception when sqlstate 'PT409' then null; end;
  perform set_config('request.jwt.claim.sub','',true);
  begin perform public.m11_test_event(c1,'bad','grant'); raise exception 'Unauthenticated webhook grant'; exception when insufficient_privilege then null; end;
  begin perform public.m11_test_event(c1,proof,'record',order_id,'12345',provider_id,100,100000,100,'ARS','approved',now()); raise exception 'Amount mismatch accepted'; exception when sqlstate 'PT409' then null; end;
  begin perform public.m11_test_event(c1,proof,'record',order_id,'12345',provider_id,2000000,999,2000000,'ARS','approved',now()); raise exception 'Fee mismatch accepted'; exception when sqlstate 'PT409' then null; end;
  begin perform public.m11_test_event(c1,proof,'record',order_id,'12345',provider_id,2000000,100000,0,'ARS','approved',now()); raise exception 'Unpaid order approved'; exception when sqlstate 'PT409' then null; end;
  begin perform public.m11_test_event(c1,proof,'record',order_id,'12345','ORD01KS5AJ6HTK2HRQ3XJ3C2JCKP9',2000000,100000,2000000,'ARS','approved',now()); raise exception 'Live order accepted'; exception when invalid_parameter_value then null; end;
  begin perform public.m11_test_event(c1,proof,'record',order_id,'12345',other_provider,2000000,100000,2000000,'ARS','approved',now()); raise exception 'Unbound order accepted'; exception when sqlstate 'PT409' then null; end;
  begin perform public.m11_test_event(c1,'bad','reconcile',order_id,'12345',provider_id,2000000,100000,2000000,'ARS','approved',now()); raise exception 'Unauthenticated reconciliation'; exception when insufficient_privilege then null; end;
  perform public.m11_test_event(c1,proof,'reconcile',order_id,'12345',provider_id,2000000,100000,2000000,'ARS','approved',now());
  if not exists(select 1 from public.payment_test_events e where e.provider_order_id=provider_id and e.status='approved' and e.last_webhook_at is null) then raise exception 'Reconciliation recorded as webhook'; end if;
  perform public.m11_test_event(c1,proof,'record',order_id,'12345',provider_id,2000000,100000,2000000,'ARS','approved',now());
  if not exists(select 1 from public.payment_test_events e where e.provider_order_id=provider_id and e.last_webhook_at is not null) then raise exception 'Webhook receipt not tracked at equal state timestamp'; end if;
  perform public.m11_test_event(c1,proof,'record',order_id,'12345',provider_id,2000000,100000,0,'ARS','processing',now()-interval '1 minute');
  perform public.m11_test_event(c1,proof,'record',order_id,'12345',provider_id,2000000,100000,2000000,'ARS','approved',now());
  perform set_config('request.jwt.claim.sub',family::text,true);
  j:=public.m11_test_order(c1,appt,'status',proof);
  if j->>'status' is distinct from 'approved' or j->>'amountCents' is distinct from '2000000' or j->>'url' is not null then raise exception 'Approval/price immutable or replay failed'; end if;
  perform public.m11_test_event(c1,proof,'record',order_id,'12345',provider_id,2000000,100000,2000000,'ARS','review',now()+interval '1 second');
  if public.m11_test_order(c1,appt,'status',proof)->>'status' is distinct from 'review' then raise exception 'Review state not preserved'; end if;
  perform set_config('request.jwt.claim.sub',vet::text,true);
  j:=public.m11_test_history(c1,proof);
  if j#>>'{orders,0,status}' is distinct from 'review' or j#>>'{orders,0,lastWebhookAt}' is null
    or j#>>'{orders,0,amountCents}' is distinct from '2000000' or j#>>'{orders,0,feeCents}' is distinct from '100000'
    then raise exception 'History state, webhook or immutable fee'; end if;
  if (select status from public.appointments where id=appt)<>'confirmed' then raise exception 'Test payment mutated clinical operation'; end if;
  raise notice 'PASS M11: pilot proof, tenant scope, owner/family, frozen amount & fee, single claim, verified test-only events, idempotency and review.';
end $$;
rollback;
