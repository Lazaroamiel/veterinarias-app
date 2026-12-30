-- Fixtures and checks below are always rolled back; no real account is modified.
begin;
do $$
declare
  super_id uuid := gen_random_uuid();
  admin_id uuid := gen_random_uuid();
  client_id uuid := gen_random_uuid();
  first_id uuid;
  second_id uuid;
  result jsonb;
  sig text := 'public.m02_clinics(text,uuid,text,text,text,text,numeric,integer,integer)';
begin
  if has_function_privilege('anon', sig, 'EXECUTE') or not has_function_privilege('authenticated', sig, 'EXECUTE') or has_table_privilege('authenticated','public.clinics','SELECT') then
    raise exception 'incorrect grants';
  end if;
  insert into auth.users(id, aud, role, email, raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
  values (super_id, 'authenticated', 'authenticated', super_id::text || '@example.invalid', '{"role":"superadmin"}', '{}', now(), now()),
    (admin_id, 'authenticated', 'authenticated', admin_id::text || '@example.invalid', '{"role":"admin"}', '{}', now(), now()),
    (client_id, 'authenticated', 'authenticated', client_id::text || '@example.invalid', '{}', '{"role":"superadmin"}', now(), now());
  insert into public.profiles(id) values (super_id),(admin_id),(client_id) on conflict do nothing;
  perform set_config('request.jwt.claim.sub', super_id::text, true);
  result := public.m02_clinics('create', null, 'Vet QA A', 'QA 1', '123');
  first_id := (result ->> 'id')::uuid;
  if first_id is null or result ->> 'reviewMinutes' <> '30' then raise exception 'create/default failed'; end if;
  second_id := (public.m02_clinics('create', null, 'Vet QA B', 'QA 2', '456') ->> 'id')::uuid;
  result := public.m02_clinics('update', first_id, 'Vet QA updated', 'QA 3', '321', null, 4500);
  if result ->> 'name' <> 'Vet QA updated' or (result ->> 'depositAmount')::numeric <> 4500 then raise exception 'update failed'; end if;
  begin
    perform public.m02_clinics('create', null, 'Invalid', 'QA', null, null);
    raise exception 'invalid input allowed';
  exception when invalid_parameter_value then null; end;
  insert into public.clinic_memberships (clinic_id,user_id) values (first_id,admin_id);
  begin
    perform public.m02_clinics('archive', first_id);
    raise exception 'assigned archive allowed';
  exception when sqlstate 'PT409' then null; end;
  perform set_config('request.jwt.claim.sub', admin_id::text, true);
  result := public.m02_clinics('list');
  if jsonb_array_length(result) <> 1 or result -> 0 ->> 'id' <> first_id::text then raise exception 'operator isolation failed'; end if;
  if public.m02_clinics('get',second_id) is not null then raise exception 'cross-clinic read allowed'; end if;
  begin
    perform public.m02_clinics('update',first_id,'Forbidden','QA','123');
    raise exception 'operator write allowed';
  exception when insufficient_privilege then null; end;
  perform set_config('request.jwt.claim.sub', client_id::text, true);
  begin
    perform public.m02_clinics('list');
    raise exception 'forged client role accepted';
  exception when insufficient_privilege then null; end;
  perform set_config('request.jwt.claim.sub', super_id::text, true);
  result := public.m02_clinics('archive',second_id);
  if result ->> 'id' <> second_id::text or public.m02_clinics('get',second_id) is not null then raise exception 'archive failed'; end if;
  update auth.users set raw_app_meta_data = '{}' where id=super_id;
  begin
    perform public.m02_clinics('list');
    raise exception 'revoked role still accepted';
  exception when insufficient_privilege then null; end;
end;
$$;
rollback;
select 'PASS: CRUD, input validation, clinic isolation, active assignment conflict, forged/revoked roles; QA rolled back' as result;
