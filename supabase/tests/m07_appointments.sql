-- M07 disposable fixture test. All changes roll back even on success.
begin;
do $$
declare
  client_a uuid:=gen_random_uuid(); client_b uuid:=gen_random_uuid(); provider uuid:=gen_random_uuid();
  provider_b uuid:=gen_random_uuid(); manager uuid:=gen_random_uuid(); platform uuid:=gen_random_uuid(); unverified uuid:=gen_random_uuid();
  c1 uuid; c2 uuid; pet_a uuid; pet_b uuid; unlinked uuid; slot_a uuid; slot_b uuid; slot_c uuid; slot_d uuid;
  start_at timestamptz:=date_trunc('hour',now())+interval '2 days'; result jsonb; app_a uuid; app_b uuid; app_c uuid;
begin
  if has_table_privilege('authenticated','public.appointments','SELECT') or has_table_privilege('authenticated','public.appointment_slots','INSERT')
    or has_function_privilege('anon','public.m07_reserve(uuid,uuid,uuid)','EXECUTE')
    or has_function_privilege('authenticated','public.m07_projection(public.appointments,public.appointment_slots,boolean)','EXECUTE')
    then raise exception 'Unsafe grants'; end if;
  insert into auth.users(id,aud,role,email,email_confirmed_at,raw_app_meta_data,raw_user_meta_data,created_at,updated_at)
    select x,'authenticated','authenticated',x::text||'@example.invalid',case when x=unverified then null else now() end,
    case when x=platform then '{"role":"superadmin"}'::jsonb else '{}'::jsonb end,'{}'::jsonb,now(),now()
    from unnest(array[client_a,client_b,provider,provider_b,manager,platform,unverified]) x;
  insert into public.profiles(id,full_name) select x,'QA '||x::text from unnest(array[client_a,client_b,provider,provider_b,manager,platform,unverified]) x on conflict do nothing;
  insert into public.clinics(name,address,phone,review_minutes) values('M07 QA A','QA','123',30) returning id into c1;
  insert into public.clinics(name,address,phone,review_minutes) values('M07 QA B','QA','456',30) returning id into c2;
  insert into public.clinic_memberships(clinic_id,user_id,role) values(c1,client_a,'client'),(c1,client_b,'client'),(c2,client_a,'client'),
    (c1,provider,'veterinarian'),(c2,provider,'veterinarian'),(c2,provider_b,'owner'),(c1,manager,'manager'),(c1,unverified,'client');
  perform set_config('request.jwt.claim.sub',client_a::text,true);
  pet_a:=(public.m05_pets('create',null,'Luna','Perro',null,3,'years',false)->>'id')::uuid;
  unlinked:=(public.m05_pets('create',null,'Sol','Gato',null,3,'years',false)->>'id')::uuid;
  perform public.m05_pets('link',pet_a,p_clinic_id=>c1); perform public.m05_pets('link',pet_a,p_clinic_id=>c2);
  begin perform public.m07_publish(c1,provider,start_at,30,1,'in-person'); raise exception 'Client publishing'; exception when insufficient_privilege then null; end;
  perform set_config('request.jwt.claim.sub',client_b::text,true);
  pet_b:=(public.m05_pets('create',null,'Toby','Perro',null,4,'years',false)->>'id')::uuid;
  perform public.m05_pets('link',pet_b,p_clinic_id=>c1);

  perform set_config('request.jwt.claim.sub',provider::text,true);
  if jsonb_array_length(public.m07_providers(c1))<>1 then raise exception 'Own provider list'; end if;
  begin perform public.m07_publish(c2,provider_b,start_at,30,1,'in-person'); raise exception 'Vet publishes for colleague'; exception when insufficient_privilege then null; end;
  begin perform public.m07_publish(c1,provider,start_at,10,1,'in-person'); raise exception 'Invalid duration'; exception when invalid_parameter_value then null; end;
  begin perform public.m07_publish(c1,provider,now()-interval '1 hour',30,1,'in-person'); raise exception 'Past slot'; exception when invalid_parameter_value then null; end;
  if public.m07_publish(c1,provider,start_at,30,3,'virtual')->>'count' is distinct from '3' then raise exception 'Batch publishing'; end if;
  select id into slot_a from public.appointment_slots where clinic_id=c1 and starts_at=start_at;
  select id into slot_b from public.appointment_slots where clinic_id=c1 and starts_at=start_at+interval '30 minutes';
  select id into slot_c from public.appointment_slots where clinic_id=c1 and starts_at=start_at+interval '60 minutes';
  begin perform public.m07_publish(c2,provider,start_at+interval '15 minutes',30,1,'virtual'); raise exception 'Provider overlap across clinics'; exception when sqlstate 'PT409' then null; end;
  result:=public.m07_slots(c1,start_at,start_at+interval '1 day');
  if jsonb_array_length(result)<>3 or result->0->>'availability' is distinct from 'available' then raise exception 'Staff slots projection'; end if;
  perform set_config('request.jwt.claim.sub',provider_b::text,true);
  perform public.m07_publish(c2,provider_b,start_at,30,1,'in-person');
  select id into slot_d from public.appointment_slots where clinic_id=c2 and starts_at=start_at;

  perform set_config('request.jwt.claim.sub',unverified::text,true);
  begin perform public.m07_slots(c1,start_at,start_at+interval '1 day'); raise exception 'Unverified access'; exception when insufficient_privilege then null; end;
  perform set_config('request.jwt.claim.sub',platform::text,true);
  begin perform public.m07_slots(c1,start_at,start_at+interval '1 day'); raise exception 'Platform access'; exception when insufficient_privilege then null; end;
  perform set_config('request.jwt.claim.sub',client_a::text,true);
  if public.m07_reserve(c1,slot_a,unlinked) is not null or public.m07_reserve(c1,slot_a,pet_b) is not null
    then raise exception 'Unlinked or other family pet'; end if;
  result:=public.m07_reserve(c1,slot_a,pet_a); app_a:=(result->>'id')::uuid;
  if result->>'status' is distinct from 'pending' or result?'clientName' or app_a is null then raise exception 'Reservation projection'; end if;
  if public.m07_reserve(c1,slot_a,pet_a)->>'id' is distinct from app_a::text then raise exception 'Retry duplicated'; end if;
  result:=public.m07_slots(c1,start_at,start_at+interval '1 day');
  if jsonb_array_length(result)<>2 or result->0?'appointment' then raise exception 'Occupied data leaked'; end if;
  begin perform public.m07_reserve(c2,slot_d,pet_a); raise exception 'Pet overlap'; exception when sqlstate 'PT409' then null; end;
  begin perform public.m07_transition(c1,app_a,'confirm'); raise exception 'Client confirms'; exception when insufficient_privilege then null; end;

  perform set_config('request.jwt.claim.sub',client_b::text,true);
  begin perform public.m07_reserve(c1,slot_a,pet_b); raise exception 'Duplicate reservation'; exception when sqlstate 'PT409' then null; end;
  begin perform public.m07_transition(c1,app_a,'cancel'); raise exception 'Other family cancels'; exception when insufficient_privilege then null; end;
  if jsonb_array_length(public.m07_my_appointments(start_at,start_at+interval '1 day'))<>0 then raise exception 'Other family booking leaked'; end if;
  perform set_config('request.jwt.claim.sub',manager::text,true);
  result:=public.m07_slots(c1,start_at,start_at+interval '1 day');
  if result->0->'appointment'->>'id' is distinct from app_a::text then raise exception 'Clinic cannot see request'; end if;
  begin perform public.m07_withdraw(c1,slot_a); raise exception 'Withdraw reserved slot'; exception when sqlstate 'PT409' then null; end;
  if public.m07_transition(c1,app_a,'confirm')->>'status' is distinct from 'confirmed' then raise exception 'Confirm failed'; end if;
  begin perform public.m07_transition(c1,app_a,'complete'); raise exception 'Future attendance'; exception when sqlstate 'PT409' then null; end;

  perform set_config('request.jwt.claim.sub',client_a::text,true);
  if public.m07_transition(c1,app_a,'cancel')->>'status' is distinct from 'cancelled' then raise exception 'Family cancellation failed'; end if;
  app_b:=(public.m07_reserve(c1,slot_b,pet_a)->>'id')::uuid;
  -- Simulate an expired request without waiting; it must release the slot.
  update public.appointments set review_until=now()-interval '1 second' where id=app_b;
  if not exists(select 1 from jsonb_array_elements(public.m07_slots(c1,start_at,start_at+interval '1 day')) x where x->>'id'=slot_b::text)
    then raise exception 'Expired slot not released'; end if;
  perform set_config('request.jwt.claim.sub',provider::text,true);
  begin perform public.m07_transition(c1,app_b,'confirm'); raise exception 'Expired confirm'; exception when sqlstate 'PT409' then null; end;
  perform public.m07_withdraw(c1,slot_c);
  perform set_config('request.jwt.claim.sub',client_b::text,true);
  app_c:=(public.m07_reserve(c1,slot_b,pet_b)->>'id')::uuid;
  if app_c=app_b or (select status from public.appointments where id=app_b)<>'expired' then raise exception 'Rebooking expired slot'; end if;
  begin perform public.m07_reserve(c1,slot_c,pet_b); raise exception 'Withdrawn booking'; exception when sqlstate 'PT409' then null; end;
  update public.clinic_memberships set is_active=false where clinic_id=c1 and user_id=provider;
  perform set_config('request.jwt.claim.sub',manager::text,true);
  begin perform public.m07_transition(c1,app_c,'confirm'); raise exception 'Confirm revoked provider'; exception when sqlstate 'PT409' then null; end;
  update public.clinics set is_active=false where id=c1;
  begin perform public.m07_slots(c1,start_at,start_at+interval '1 day'); raise exception 'Suspended access'; exception when insufficient_privilege then null; end;
  perform set_config('request.jwt.claim.sub',client_b::text,true);
  if public.m07_transition(c1,app_c,'cancel')->>'status' is distinct from 'cancelled' then raise exception 'Cannot cancel suspended clinic'; end if;
  if jsonb_array_length(public.m07_my_appointments(start_at,start_at+interval '1 day'))<>1 then raise exception 'Family history lost'; end if;
end $$;
rollback;
select 'PASS M07: clinic slots, provider/pet overlap, exclusive reservations, expiration, cancellation, scope, revocation' as result;
