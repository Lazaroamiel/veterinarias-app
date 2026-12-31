-- Disposable QA data only.
begin;
do $$
declare oa uuid:=gen_random_uuid(); ob uuid:=gen_random_uuid(); a uuid:=gen_random_uuid(); b uuid:=gen_random_uuid();
  c1 uuid;c2 uuid;s1 text;s2 text;p1 uuid;p2 uuid;pb uuid;req uuid:=gen_random_uuid();oid uuid;oid2 uuid;
  j jsonb;cart jsonb;
begin
  if has_table_privilege('authenticated','public.store_orders','SELECT')
    or has_table_privilege('authenticated','public.store_order_items','INSERT')
    or has_function_privilege('anon','public.m13_orders(text,uuid,text,uuid,jsonb,uuid,text,integer,integer)','EXECUTE')
    or has_function_privilege('authenticated','public.m13_order_projection(public.store_orders,boolean)','EXECUTE')
    then raise exception 'Unsafe order privileges'; end if;
  insert into auth.users(id,aud,role,email,email_confirmed_at,raw_app_meta_data,raw_user_meta_data,created_at,updated_at)
    select x,'authenticated','authenticated',x::text||'@example.invalid',now(),'{}'::jsonb,'{}'::jsonb,now(),now()
    from unnest(array[oa,ob,a,b]) x;
  insert into public.profiles(id,full_name) select x,'QA' from unnest(array[oa,ob,a,b]) x on conflict do nothing;
  insert into public.clinics(name,address,phone) values('Order QA A','QA','123') returning id,portal_slug into c1,s1;
  insert into public.clinics(name,address,phone) values('Order QA B','QA','456') returning id,portal_slug into c2,s2;
  insert into public.clinic_memberships(clinic_id,user_id,role) values
    (c1,oa,'owner'),(c2,ob,'owner'),(c1,a,'client'),(c1,b,'client'),(c2,a,'client');
  insert into public.store_products(clinic_id,name,category,price_cents,stock,published) values(c1,'Collar','Accesorios',10000,3,true) returning id into p1;
  insert into public.store_products(clinic_id,name,category,price_cents,stock,published) values(c1,'Alimento','Comida',1500,1,false) returning id into p2;
  insert into public.store_products(clinic_id,name,category,price_cents,stock,published) values(c2,'B','Comida',10000,4,true) returning id into pb;
  perform set_config('request.jwt.claim.sub',a::text,true);
  cart:=jsonb_build_array(jsonb_build_object('productId',p1,'quantity',2,'priceCents',10000));
  begin perform public.m13_orders(null,c1,'create',req,cart); raise exception 'Central client wrote'; exception when insufficient_privilege then null; end;
  begin perform public.m13_orders('portal:'||s2,c1,'create',req,cart); raise exception 'Wrong portal wrote'; exception when insufficient_privilege then null; end;
  begin perform public.m13_orders('portal:'||s1,c1,'create',req,jsonb_build_array(jsonb_build_object('productId',pb,'quantity',1,'priceCents',10000))); raise exception 'Other clinic product'; exception when sqlstate 'PT409' then null; end;
  begin perform public.m13_orders('portal:'||s1,c1,'create',req,jsonb_build_array(jsonb_build_object('productId',p2,'quantity',1,'priceCents',1500))); raise exception 'Draft ordered'; exception when sqlstate 'PT409' then null; end;
  begin perform public.m13_orders('portal:'||s1,c1,'create',req,jsonb_build_array(jsonb_build_object('productId',p1,'quantity',1,'priceCents',1))); raise exception 'Tampered price'; exception when sqlstate 'PT409' then null; end;
  begin perform public.m13_orders('portal:'||s1,c1,'create',req,cart||cart); raise exception 'Duplicate accepted'; exception when invalid_parameter_value then null; end;
  begin perform public.m13_orders('portal:'||s1,c1,'create',req,cart||jsonb_build_array(jsonb_build_object('productId',p2,'quantity',1,'priceCents',1500))); raise exception 'Partial order'; exception when sqlstate 'PT409' then null; end;
  if (select stock from public.store_products where id=p1)<>3 then raise exception 'Failed orders changed stock'; end if;
  j:=public.m13_orders('portal:'||s1,c1,'create',req,cart); oid:=(j->>'id')::uuid;
  if oid is null or j->>'totalCents' is distinct from '20000' or j->>'status' is distinct from 'pending' or j?'clientEmail'
    or j->'items'->0->>'quantity' is distinct from '2' then raise exception 'Snapshot or total incorrect'; end if;
  if (select stock from public.store_products where id=p1)<>1 then raise exception 'Stock not decremented'; end if;
  if (public.m13_orders('portal:'||s1,c1,'create',req,cart)->>'id')::uuid is distinct from oid or (select stock from public.store_products where id=p1)<>1 then raise exception 'Retry duplicated order'; end if;
  begin perform public.m13_orders('portal:'||s1,c1,'create',req,jsonb_build_array(jsonb_build_object('productId',p1,'quantity',1,'priceCents',10000))); raise exception 'Modified retry accepted'; exception when sqlstate 'PT409' then null; end;
  begin perform public.m13_orders('portal:'||s1,c1,'create',gen_random_uuid(),cart); raise exception 'Oversold'; exception when sqlstate 'PT409' then null; end;
  if public.m13_orders('portal:'||s2,c2,'list')->>'total' is distinct from '0' then raise exception 'Other clinic history exposed'; end if;
  begin perform public.m13_orders('portal:'||s1,c1,'transition',p_order_id=>oid,p_status=>'ready'); raise exception 'Client set ready'; exception when insufficient_privilege then null; end;
  perform set_config('request.jwt.claim.sub',b::text,true);
  if public.m13_orders('portal:'||s1,c1,'list')->>'total' is distinct from '0' or public.m13_orders('portal:'||s1,c1,'transition',p_order_id=>oid,p_status=>'cancelled') is not null then raise exception 'Another customer order visible'; end if;
  perform set_config('request.jwt.claim.sub',ob::text,true);
  if public.m13_orders(null,c2,'transition',p_order_id=>oid,p_status=>'cancelled') is not null then raise exception 'Cross clinic cancellation'; end if;
  perform set_config('request.jwt.claim.sub',oa::text,true);
  j:=public.m13_orders(null,c1,'list');
  if j->>'total' is distinct from '1' or not(j->'items'->0?'clientEmail') then raise exception 'Manager listing failed'; end if;
  perform public.m13_orders(null,c1,'transition',p_order_id=>oid,p_status=>'ready');
  perform set_config('request.jwt.claim.sub',a::text,true);
  begin perform public.m13_orders('portal:'||s1,c1,'transition',p_order_id=>oid,p_status=>'cancelled'); raise exception 'Customer cancelled ready order'; exception when sqlstate 'PT409' then null; end;
  perform set_config('request.jwt.claim.sub',oa::text,true);
  perform public.m13_orders(null,c1,'transition',p_order_id=>oid,p_status=>'cancelled');
  perform public.m13_orders(null,c1,'transition',p_order_id=>oid,p_status=>'cancelled');
  if (select stock from public.store_products where id=p1)<>3 then raise exception 'Stock restoration not idempotent'; end if;
  perform set_config('request.jwt.claim.sub',a::text,true);
  oid2:=(public.m13_orders('portal:'||s1,c1,'create',gen_random_uuid(),cart)->>'id')::uuid;
  perform set_config('request.jwt.claim.sub',oa::text,true);
  perform public.m13_orders(null,c1,'transition',p_order_id=>oid2,p_status=>'ready');
  perform public.m13_orders(null,c1,'transition',p_order_id=>oid2,p_status=>'completed');
  begin perform public.m13_orders(null,c1,'transition',p_order_id=>oid2,p_status=>'cancelled'); raise exception 'Completed order cancelled'; exception when sqlstate 'PT409' then null; end;
  update public.store_products set price_cents=20000 where id=p1;
  j:=public.m13_orders(null,c1,'list',p_status=>'completed');
  if j->'items'->0->'items'->0->>'priceCents' is distinct from '10000' or (select stock from public.store_products where id=p1)<>1 then raise exception 'Historical price or stock changed'; end if;
  raise notice 'PASS M13 isolation, validation, price snapshots, atomic stock, idempotency and transitions';
end $$;
rollback;
