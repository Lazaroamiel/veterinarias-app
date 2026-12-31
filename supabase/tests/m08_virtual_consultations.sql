-- M08 QA: this transaction restores all fixtures, including any existing backend proof.
begin;
do $$
declare
  client_a uuid:=gen_random_uuid(); client_b uuid:=gen_random_uuid(); vet_a uuid:=gen_random_uuid();
  vet_b uuid:=gen_random_uuid(); manager uuid:=gen_random_uuid(); c1 uuid; c2 uuid;
  p1 uuid; p2 uuid; s1 uuid; s2 uuid; s3 uuid; a1 uuid; a2 uuid; a3 uuid; claim uuid; r jsonb;
  proof text:=replace(gen_random_uuid()::text||gen_random_uuid()::text,'-','');
  code1 text:='https://meet.google.com/'||translate(substr(replace(gen_random_uuid()::text,'-',''),1,3),'0123456789abcdef','abcdefghijklmnop')||'-'||translate(substr(replace(gen_random_uuid()::text,'-',''),1,4),'0123456789abcdef','abcdefghijklmnop')||'-'||translate(substr(replace(gen_random_uuid()::text,'-',''),1,3),'0123456789abcdef','abcdefghijklmnop');
  code2 text:='https://meet.google.com/'||translate(substr(replace(gen_random_uuid()::text,'-',''),1,3),'0123456789abcdef','abcdefghijklmnop')||'-'||translate(substr(replace(gen_random_uuid()::text,'-',''),1,4),'0123456789abcdef','abcdefghijklmnop')||'-'||translate(substr(replace(gen_random_uuid()::text,'-',''),1,3),'0123456789abcdef','abcdefghijklmnop');
  start_at timestamptz:=date_trunc('hour',now())+interval '2 days';
begin
  if has_table_privilege('authenticated','public.meet_connections','SELECT') or has_table_privilege('authenticated','public.meet_backend_key','SELECT')
    or has_function_privilege('anon','public.m08_room(uuid,uuid,text,uuid,text,text)','EXECUTE')
    or has_function_privilege('authenticated','public.m08_backend_authorized(text)','EXECUTE') then raise exception 'Unsafe M08 grants'; end if;
  insert into public.meet_backend_key(id,proof_hash) values(true,encode(sha256(convert_to(proof,'UTF8')),'hex'))
    on conflict(id) do update set proof_hash=excluded.proof_hash;
  insert into auth.users(id,aud,role,email,email_confirmed_at,raw_app_meta_data,raw_user_meta_data,created_at,updated_at)
    select x,'authenticated','authenticated',x::text||'@example.invalid',now(),'{}','{}',now(),now()
    from unnest(array[client_a,client_b,vet_a,vet_b,manager]) x;
  insert into public.profiles(id,full_name) select x,'QA '||x::text from unnest(array[client_a,client_b,vet_a,vet_b,manager]) x on conflict do nothing;
  insert into public.clinics(name,address,phone,review_minutes) values('M08 QA A','QA','123',30) returning id into c1;
  insert into public.clinics(name,address,phone,review_minutes) values('M08 QA B','QA','456',30) returning id into c2;
  insert into public.clinic_memberships(clinic_id,user_id,role) values(c1,client_a,'client'),(c1,client_b,'client'),
    (c1,vet_a,'veterinarian'),(c1,manager,'manager'),(c2,vet_a,'veterinarian'),(c2,vet_b,'owner');
  perform set_config('request.jwt.claim.sub',vet_a::text,true);
  perform public.m07_publish(c1,vet_a,start_at,30,2,'virtual');
  perform public.m07_publish(c1,vet_a,start_at+interval '1 hour',30,1,'in-person');
  select id into s1 from public.appointment_slots where clinic_id=c1 and starts_at=start_at;
  select id into s2 from public.appointment_slots where clinic_id=c1 and starts_at=start_at+interval '30 minutes';
  select id into s3 from public.appointment_slots where clinic_id=c1 and starts_at=start_at+interval '1 hour';
  begin perform public.m08_connection(c1,'save',repeat('a',64)); raise exception 'Unsigned grant'; exception when insufficient_privilege then null; end;
  if public.m08_connection(c1,'save',repeat('a',64),proof)->>'connected' is distinct from 'true' then raise exception 'Connect failed'; end if;
  if public.m08_connection(c2,'status')->>'connected' is distinct from 'false' then raise exception 'Cross-clinic grant'; end if;
  begin perform public.m08_connection(c1,'load'); raise exception 'Unsigned grant read'; exception when insufficient_privilege then null; end;
  if public.m08_connection(c1,'load',null,proof)->>'sealedToken' is distinct from repeat('a',64) then raise exception 'Authorized grant reuse failed'; end if;
  if public.m08_connection(c2,'load',null,proof)?'sealedToken' then raise exception 'Cross-clinic grant read'; end if;
  perform set_config('request.jwt.claim.sub',client_a::text,true);
  p1:=(public.m05_pets('create',null,'Luna','Perro',null,3,'years',false)->>'id')::uuid;
  perform public.m05_pets('link',p1,p_clinic_id=>c1);
  a1:=(public.m07_reserve(c1,s1,p1)->>'id')::uuid;
  a3:=(public.m07_reserve(c1,s3,p1)->>'id')::uuid;
  begin perform public.m08_room(c1,a1,'publish',null,code1); raise exception 'Client publishes'; exception when insufficient_privilege then null; end;
  perform set_config('request.jwt.claim.sub',client_b::text,true);
  p2:=(public.m05_pets('create',null,'Toby','Perro',null,4,'years',false)->>'id')::uuid;
  perform public.m05_pets('link',p2,p_clinic_id=>c1);
  a2:=(public.m07_reserve(c1,s2,p2)->>'id')::uuid;
  perform set_config('request.jwt.claim.sub',manager::text,true);
  begin perform public.m08_connection(c1,'status'); raise exception 'Manager reads grant'; exception when insufficient_privilege then null; end;
  begin perform public.m08_connection(c1,'load',null,proof); raise exception 'Manager loads grant'; exception when insufficient_privilege then null; end;
  begin perform public.m08_room(c1,a1,'publish',null,code1); raise exception 'Pending room'; exception when sqlstate 'PT409' then null; end;
  perform public.m07_transition(c1,a1,'confirm'); perform public.m07_transition(c1,a2,'confirm'); perform public.m07_transition(c1,a3,'confirm');
  begin perform public.m08_room(c1,a3,'publish',null,code1); raise exception 'In-person room'; exception when sqlstate 'PT409' then null; end;
  begin perform public.m08_room(c1,a1,'publish',null,'https://meet.google.com.evil.invalid/abc-defg-hij'); raise exception 'Unsafe URL'; exception when invalid_parameter_value then null; end;
  begin perform public.m08_room(c1,a1,'claim'); raise exception 'Unsigned claim'; exception when insufficient_privilege then null; end;
  r:=public.m08_room(c1,a1,'claim',null,null,proof); claim:=(r->>'claim')::uuid;
  if claim is null or r->>'sealedToken' is distinct from repeat('a',64) then raise exception 'Claim grant'; end if;
  if (r->>'startsAt')::timestamptz is distinct from start_at or (r->>'endsAt')::timestamptz is distinct from (start_at+interval '30 minutes') then raise exception 'Calendar event timestamps'; end if;
  begin perform public.m08_room(c1,a1,'claim',null,null,proof); raise exception 'Double claim'; exception when sqlstate 'PT409' then null; end;
  begin perform public.m08_room(c1,a1,'publish',null,code1); raise exception 'Manual racing claim'; exception when sqlstate 'PT409' then null; end;
  begin perform public.m08_room(c1,a1,'publish',gen_random_uuid(),code1,proof); raise exception 'Forged claim'; exception when sqlstate 'PT409' then null; end;
  r:=public.m08_room(c1,a1,'publish',claim,code1,proof);
  if r->>'meetingUrl' is distinct from code1 or r?'sealedToken' or r?'claim' then raise exception 'Room projection'; end if;
  begin perform public.m08_room(c1,a2,'publish',null,code1); raise exception 'Reused URL'; exception when sqlstate 'PT409' then null; end;
  if public.m08_room(c1,a2,'publish',null,code2)->>'meetingUrl' is distinct from code2 then raise exception 'Manual publish failed'; end if;
  perform set_config('request.jwt.claim.sub',vet_b::text,true);
  begin perform public.m08_room(c1,a1,'claim',null,null,proof); raise exception 'Cross-clinic claim'; exception when insufficient_privilege then null; end;
  perform set_config('request.jwt.claim.sub',client_a::text,true);
  r:=public.m07_my_appointments(start_at,start_at+interval '1 day');
  if r->0->>'meetingUrl' is distinct from code1 or r->1->>'meetingUrl' is not null or jsonb_array_length(r)<>2 then raise exception 'Family room projection'; end if;
  perform public.m07_transition(c1,a1,'cancel');
  if public.m07_my_appointments(start_at,start_at+interval '1 day')->0->>'meetingUrl' is not null then raise exception 'Cancelled room leaked'; end if;
  perform set_config('request.jwt.claim.sub',client_b::text,true);
  if public.m07_my_appointments(start_at,start_at+interval '1 day')->0->>'meetingUrl' is distinct from code2 then raise exception 'Other family room'; end if;
  perform public.m05_pets('unlink',p2,p_clinic_id=>c1);
  if public.m07_my_appointments(start_at,start_at+interval '1 day')->0->>'meetingUrl' is not null then raise exception 'Revoked room leaked'; end if;
  perform set_config('request.jwt.claim.sub',vet_a::text,true);
  if public.m08_connection(c1,'disconnect')->>'connected' is distinct from 'false' then raise exception 'Disconnect failed'; end if;
end $$;
rollback;
select 'PASS M08: private grants, claims, valid unique Meet links, family scope, cancellation and revocation' as result;
