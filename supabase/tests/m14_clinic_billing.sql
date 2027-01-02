begin;
do $$
declare admin_id uuid:=gen_random_uuid(); owner_id uuid:=gen_random_uuid(); buyer_id uuid:=gen_random_uuid();
  cid uuid; other_cid uuid; oid uuid; rev uuid; j jsonb;
begin
  if has_table_privilege('authenticated','public.clinic_billing_assignments','SELECT')
    or has_function_privilege('anon','public.m14_clinic_billing(uuid,text,text,uuid)','EXECUTE')
    or has_function_privilege('anon','public.m14_store_payment_quote(text,uuid,uuid)','EXECUTE')
    then raise exception 'Unsafe privileges'; end if;
  insert into auth.users(id,aud,role,email,email_confirmed_at,raw_app_meta_data,raw_user_meta_data,created_at,updated_at)
    select x,'authenticated','authenticated',x::text||'@example.invalid',now(),
      case when x=admin_id then '{"role":"superadmin"}'::jsonb else '{}'::jsonb end,'{}'::jsonb,now(),now()
      from unnest(array[admin_id,owner_id,buyer_id]) x;
  insert into public.profiles(id,full_name) select x,'QA' from unnest(array[admin_id,owner_id,buyer_id]) x on conflict do nothing;
  insert into public.clinics(name,address,phone) values('Billing QA','QA','123') returning id into cid;
  insert into public.clinics(name,address,phone) values('Other billing QA','QA','456') returning id into other_cid;
  insert into public.clinic_memberships(clinic_id,user_id,role) values(cid,owner_id,'owner'),(cid,buyer_id,'client'),(other_cid,owner_id,'owner');
  insert into public.store_orders(clinic_id,client_id,request_id,request_items,client_name,client_email,total_cents)
    values(cid,buyer_id,gen_random_uuid(),'[]','QA','qa@example.invalid',10001) returning id into oid;
  perform set_config('request.jwt.claim.sub',owner_id::text,true);
  begin perform public.m14_clinic_billing(cid,'assign','essential'); raise exception 'Owner assigned plan'; exception when insufficient_privilege then null; end;
  j:=public.m14_store_payment_quote(null,cid,oid);
  if j->>'quoteAvailable' is distinct from 'false' or j->>'checkoutEnabled' is distinct from 'false' then raise exception 'Unassigned quote enabled'; end if;
  if public.m14_store_payment_quote(null,other_cid,oid) is not null then raise exception 'Cross clinic order'; end if;
  perform set_config('request.jwt.claim.sub',admin_id::text,true);
  j:=public.m14_clinic_billing(cid,'assign','essential'); rev:=(j->>'revision')::uuid;
  if rev is null or j->>'subscriptionEnabled' is distinct from 'false' then raise exception 'Assignment invalid'; end if;
  begin perform public.m14_clinic_billing(cid,'assign','premium'); raise exception 'Stale revision accepted'; exception when sqlstate 'PT409' then null; end;
  update public.billing_plans set product_fee_bps=500 where code='essential';
  perform set_config('request.jwt.claim.sub',owner_id::text,true);
  j:=public.m14_store_payment_quote(null,cid,oid);
  if j->>'feeCents' is distinct from '500' or j->>'amountCents' is distinct from '10001'
    or j->>'sellerGrossBeforeProviderFeesCents' is distinct from '9501'
    or j->>'checkoutEnabled' is distinct from 'false' then raise exception 'Bad quote: %',j; end if;
  perform set_config('request.jwt.claim.sub',buyer_id::text,true);
  begin perform public.m14_store_payment_quote(null,cid,oid); raise exception 'Customer reads margin'; exception when insufficient_privilege then null; end;
  perform set_config('request.jwt.claim.sub',owner_id::text,true);
  update public.store_orders set status='cancelled' where id=oid;
  if public.m14_store_payment_quote(null,cid,oid)->>'quoteAvailable' is distinct from 'false' then raise exception 'Cancelled quote enabled'; end if;
  raise notice 'PASS M14-C plan authorization, revision, isolation, fee and disabled checkout';
end $$;
rollback;
