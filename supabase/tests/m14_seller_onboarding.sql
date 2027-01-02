begin;
do $$
declare owner_id uuid:=gen_random_uuid(); buyer uuid:=gen_random_uuid(); admin_id uuid:=gen_random_uuid();
  cid uuid; j jsonb; revision uuid; proof text:=repeat('q',48);
begin
  if has_table_privilege('authenticated','public.payment_live_candidates','SELECT') or has_function_privilege('anon','public.m14_live_review(uuid,text,text,uuid,text)','EXECUTE') then raise exception 'Unsafe grants'; end if;
  insert into auth.users(id,aud,role,email,email_confirmed_at,raw_app_meta_data,raw_user_meta_data,created_at,updated_at)
    select x,'authenticated','authenticated',x::text||'@example.invalid',now(),case when x=admin_id then '{"role":"superadmin"}'::jsonb else '{}'::jsonb end,'{}'::jsonb,now(),now() from unnest(array[owner_id,buyer,admin_id]) x;
  insert into public.profiles(id,full_name) select x,'Test '||x::text from unnest(array[owner_id,buyer,admin_id]) x on conflict do nothing;
  insert into public.clinics(name,address,phone) values('M14 seller QA','QA','123') returning id into cid;
  insert into public.clinic_memberships(clinic_id,user_id,role) values(cid,owner_id,'owner'),(cid,buyer,'client');
  insert into public.payment_live_config(clinic_id,proof_hash,fee_bps) values(cid,encode(sha256(convert_to(proof,'UTF8')),'hex'),500);
  perform set_config('request.jwt.claim.sub',buyer::text,true);
  begin perform public.m14_live_onboarding(cid,'stage',proof,'12345',repeat('a',80),now()+interval '1 day'); raise exception 'Client stages seller'; exception when insufficient_privilege then null; end;
  begin perform public.m14_live_order(cid,gen_random_uuid(),'claim',proof); raise exception 'Order without buyer'; exception when insufficient_privilege then null; end;
  perform set_config('request.jwt.claim.sub',owner_id::text,true);
  j:=public.m14_live_onboarding(cid,'stage',proof,'12345',repeat('a',80),now()+interval '1 day');
  if j->>'approvalPending' is distinct from 'true' or j?'sealedGrant' or exists(select 1 from public.payment_live_settings where clinic_id=cid) then raise exception 'Candidate leaks or promoted'; end if;
  begin perform public.m14_live_review(cid,'status',proof); raise exception 'Owner reviews'; exception when insufficient_privilege then null; end;
  perform set_config('request.jwt.claim.sub',admin_id::text,true);
  j:=public.m14_live_review(cid,'status',proof); revision:=(j->>'revision')::uuid;
  if revision is null or j?'sealedGrant' then raise exception 'Review data invalid'; end if;
  begin perform public.m14_live_review(cid,'approve',proof,gen_random_uuid(),'12345'); raise exception 'Wrong revision accepted'; exception when sqlstate 'PT409' then null; end;
  begin perform public.m14_live_review(cid,'approve',proof,revision,'999'); raise exception 'Wrong seller accepted'; exception when sqlstate 'PT409' then null; end;
  j:=public.m14_live_review(cid,'approve',proof,revision,'12345');
  if j->>'approved' is distinct from 'true' or j->>'paymentEnabled' is distinct from 'false'
    or exists(select 1 from public.payment_live_candidates where clinic_id=cid)
    or not exists(select 1 from public.payment_live_config where clinic_id=cid and expected_seller='12345' and buyer_id is null) then raise exception 'Approval must not enable payments'; end if;
  perform set_config('request.jwt.claim.sub',buyer::text,true);
  begin perform public.m14_live_order(cid,gen_random_uuid(),'claim',proof); raise exception 'Approved seller enables order'; exception when insufficient_privilege then null; end;
end $$;
rollback;
