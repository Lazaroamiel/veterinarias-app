-- Isolated disposable fixtures, no money movement or clinical data.
begin;
do $$
declare owner_a uuid:=gen_random_uuid(); manager_a uuid:=gen_random_uuid(); owner_b uuid:=gen_random_uuid();
  family uuid:=gen_random_uuid(); vet uuid:=gen_random_uuid(); outsider uuid:=gen_random_uuid();
  c1 uuid; c2 uuid; s1 text; s2 text; product_a uuid; draft_a uuid; product_b uuid; j jsonb;
begin
  if has_table_privilege('authenticated','public.store_products','SELECT')
    or has_table_privilege('authenticated','public.store_products','INSERT')
    or has_function_privilege('anon','public.m12_store(text,uuid,text,uuid,text,text,text,bigint,integer,boolean,bigint,text,integer,integer)','EXECUTE')
    or has_function_privilege('authenticated','public.m12_product_projection(public.store_products,boolean)','EXECUTE')
    then raise exception 'Unsafe catalog privileges'; end if;
  insert into auth.users(id,aud,role,email,email_confirmed_at,raw_app_meta_data,raw_user_meta_data,created_at,updated_at)
    select x,'authenticated','authenticated',x::text||'@example.invalid',now(),'{}'::jsonb,'{}'::jsonb,now(),now()
    from unnest(array[owner_a,manager_a,owner_b,family,vet,outsider]) x;
  insert into public.profiles(id,full_name) select x,'QA' from unnest(array[owner_a,manager_a,owner_b,family,vet,outsider]) x on conflict do nothing;
  insert into public.clinics(name,address,phone) values('Store QA A','QA','123') returning id,portal_slug into c1,s1;
  insert into public.clinics(name,address,phone) values('Store QA B','QA','456') returning id,portal_slug into c2,s2;
  insert into public.clinic_memberships(clinic_id,user_id,role) values
    (c1,owner_a,'owner'),(c1,manager_a,'manager'),(c2,owner_b,'owner'),
    (c1,family,'client'),(c2,family,'client'),(c1,vet,'veterinarian');
  perform set_config('request.jwt.claim.sub',owner_a::text,true);
  product_a:=(public.m12_store(null,c1,'create',p_name=>'Collar A',p_category=>'Accesorios',p_price_cents=>119900,p_stock=>3,p_published=>true)->>'id')::uuid;
  draft_a:=(public.m12_store(null,c1,'create',p_name=>'Borrador A',p_category=>'Alimentos',p_price_cents=>99900,p_stock=>0,p_published=>false)->>'id')::uuid;
  if product_a is null or draft_a is null then raise exception 'Create product failed'; end if;
  j:=public.m12_store(null,c1,'list');
  if j->>'total' is distinct from '2' or not(j->'items'->0?'stock') then raise exception 'Management projection'; end if;
  begin perform public.m12_store(null,c2,'list'); raise exception 'Other clinic owner access'; exception when insufficient_privilege then null; end;
  begin perform public.m12_store('portal:'||s2,c1,'list'); raise exception 'Mismatched portal'; exception when insufficient_privilege then null; end;
  begin perform public.m12_store(null,c1,'create',p_name=>'Invalid',p_category=>'Invalid',p_price_cents=>-1,p_stock=>1,p_published=>true); raise exception 'Negative price'; exception when invalid_parameter_value then null; end;
  perform set_config('request.jwt.claim.sub',owner_b::text,true);
  product_b:=(public.m12_store(null,c2,'create',p_name=>'Alimento B',p_category=>'Alimentos',p_price_cents=>100000,p_stock=>2,p_published=>true)->>'id')::uuid;
  if public.m12_store(null,c2,'update',product_a,'No','No','',100,1,true,1) is not null then raise exception 'Cross-clinic update'; end if;
  perform set_config('request.jwt.claim.sub',manager_a::text,true);
  j:=public.m12_store(null,c1,'update',product_a,'Collar A','Accesorios','Descripción',123400,0,true,1);
  if j->>'revision' is distinct from '2' or j->>'available' is distinct from 'false' then raise exception 'Manager write or availability failed'; end if;
  begin perform public.m12_store(null,c1,'update',product_a,'Stale','Accesorios','',100,1,true,1); raise exception 'Stale revision accepted'; exception when sqlstate 'PT409' then null; end;
  perform set_config('request.jwt.claim.sub',family::text,true);
  j:=public.m12_store('portal:'||s1,c1,'list');
  if j->>'total' is distinct from '1' or j->'items'->0->>'id' is distinct from product_a::text
    or j->'items'->0?'stock' or j->'items'->0?'revision' or j->'items'->0?'published'
    or j->'items'->0->>'priceCents' is distinct from '123400' or j->'items'->0->>'available' is distinct from 'false'
    then raise exception 'Published catalog and safe projection'; end if;
  if public.m12_store('portal:'||s1,c1,'list',p_query=>'ALIMENTOS')->>'total' is distinct from '0'
    or public.m12_store('portal:'||s1,c1,'list',p_query=>'collar',p_limit=>1,p_offset=>1)->'items'<>'[]'::jsonb then raise exception 'Search or pagination'; end if;
  j:=public.m12_store('portal:'||s2,c2,'list');
  if j->>'total' is distinct from '1' or j->'items'->0->>'id' is distinct from product_b::text then raise exception 'Cross-portal exposure'; end if;
  begin perform public.m12_store(null,c1,'list'); raise exception 'Central catalog visible to client'; exception when insufficient_privilege then null; end;
  begin perform public.m12_store('portal:'||s2,c1,'list'); raise exception 'Cross-portal access'; exception when insufficient_privilege then null; end;
  begin perform public.m12_store('portal:'||s1,c1,'update',product_a,'Tampered','Accesorios','',1,99,true,2); raise exception 'Client writes'; exception when insufficient_privilege then null; end;
  perform set_config('request.jwt.claim.sub',vet::text,true);
  begin perform public.m12_store(null,c1,'list'); raise exception 'Unexpected veterinarian access'; exception when insufficient_privilege then null; end;
  perform set_config('request.jwt.claim.sub',outsider::text,true);
  begin perform public.m12_store('portal:'||s1,c1,'list'); raise exception 'No membership access'; exception when insufficient_privilege then null; end;
  perform set_config('request.jwt.claim.sub',manager_a::text,true);
  perform public.m12_store(null,c1,'update',product_a,'Collar A','Accesorios','',123400,0,false,2);
  perform set_config('request.jwt.claim.sub',family::text,true);
  if public.m12_store('portal:'||s1,c1,'list')->>'total' is distinct from '0' then raise exception 'Unpublished item visible'; end if;
  update public.clinics set is_active=false where id=c2;
  begin perform public.m12_store('portal:'||s2,c2,'list'); raise exception 'Suspended clinic visible'; exception when insufficient_privilege then null; end;
  raise notice 'PASS M12: owner/manager permissions, client portal scope, safe projection, drafts, search, price/stock, optimistic concurrency, suspension.';
end $$;
rollback;
