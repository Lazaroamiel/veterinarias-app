-- M13: unpaid pickup orders. No payment status, collection or fulfillment integration.
begin;
create table public.store_orders (
  id uuid primary key default gen_random_uuid(),
  clinic_id uuid not null references public.clinics(id) on delete restrict,
  client_id uuid not null references auth.users(id) on delete restrict,
  request_id uuid not null,
  request_items jsonb not null,
  client_name text not null,
  client_email text not null,
  status text not null default 'pending' check(status in ('pending','ready','completed','cancelled')),
  total_cents bigint not null check(total_cents between 1 and 1980000000000),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique(clinic_id,client_id,request_id)
);
create table public.store_order_items (
  order_id uuid not null references public.store_orders(id) on delete restrict,
  product_id uuid not null references public.store_products(id) on delete restrict,
  name text not null,
  unit_price_cents bigint not null check(unit_price_cents between 1 and 1000000000),
  quantity integer not null check(quantity between 1 and 99),
  primary key(order_id,product_id)
);
create index store_orders_clinic_idx on public.store_orders(clinic_id,created_at desc,id);
create index store_orders_client_idx on public.store_orders(clinic_id,client_id,created_at desc,id);
alter table public.store_orders enable row level security;
alter table public.store_order_items enable row level security;
revoke all on public.store_orders,public.store_order_items from public,anon,authenticated;

create function public.m13_order_projection(r public.store_orders,p_manage boolean) returns jsonb
language sql stable security definer set search_path='' as $$
  select jsonb_build_object('id',r.id,'status',r.status,'totalCents',r.total_cents,'currency','ARS',
    'createdAt',r.created_at,'updatedAt',r.updated_at,'items',
    (select coalesce(jsonb_agg(jsonb_build_object('productId',i.product_id,'name',i.name,'priceCents',i.unit_price_cents,'quantity',i.quantity)
      order by i.name,i.product_id),'[]'::jsonb) from public.store_order_items i where i.order_id=r.id))
    || case when p_manage then jsonb_build_object('clientName',r.client_name,'clientEmail',r.client_email) else '{}'::jsonb end
$$;
revoke all on function public.m13_order_projection(public.store_orders,boolean) from public,anon,authenticated;

create function public.m13_orders(p_hostname text,p_clinic_id uuid,p_action text,
  p_request_id uuid default null,p_items jsonb default null,p_order_id uuid default null,
  p_status text default null,p_limit integer default 20,p_offset integer default 0) returns jsonb
language plpgsql security definer set search_path='' as $$
declare a record; role_name text; manage boolean; r public.store_orders%rowtype;
  prod public.store_products%rowtype; line record; x jsonb; normalized jsonb; data jsonb; total bigint; label text;
begin
  select * into a from public.m03_actor();
  if not found or p_clinic_id is null then raise exception 'Active account and clinic required' using errcode='42501'; end if;
  if p_hostname is not null and public.m09_host_clinic(p_hostname) is distinct from p_clinic_id then
    raise exception 'Clinic portal mismatch' using errcode='42501'; end if;
  perform 1 from public.clinics where id=p_clinic_id and is_active for share;
  if not found then raise exception 'Active clinic required' using errcode='42501'; end if;
  role_name:=public.m07_role(p_clinic_id,a.id);
  manage:=coalesce(role_name in ('owner','manager'),false);
  if not manage and (role_name is distinct from 'client' or p_hostname is null) then
    raise exception 'Order access denied' using errcode='42501'; end if;
  if p_action='list' then
    if p_limit is null or p_limit not between 1 and 50 or p_offset is null or p_offset not between 0 and 100000
      or (p_status is not null and p_status not in ('pending','ready','completed','cancelled'))
      then raise exception 'Invalid filters' using errcode='22023'; end if;
    select count(*) into total from public.store_orders o where o.clinic_id=p_clinic_id
      and (manage or o.client_id=a.id) and (p_status is null or o.status=p_status);
    select coalesce(jsonb_agg(public.m13_order_projection(p.order_row,manage) order by p.created_at desc,p.id desc),'[]'::jsonb) into data
      from (select o as order_row,o.created_at,o.id from public.store_orders o where o.clinic_id=p_clinic_id
        and (manage or o.client_id=a.id) and (p_status is null or o.status=p_status)
        order by o.created_at desc,o.id desc limit p_limit offset p_offset) p;
    return jsonb_build_object('items',data,'total',total,'limit',p_limit,'offset',p_offset);
  end if;
  if p_action='create' then
    if manage then raise exception 'Client role required' using errcode='42501'; end if;
    if p_request_id is null or p_items is null or jsonb_typeof(p_items)<>'array'
      then raise exception 'Invalid cart' using errcode='22023'; end if;
    if jsonb_array_length(p_items) not between 1 and 20 then raise exception 'Invalid cart size' using errcode='22023'; end if;
    for x in select value from jsonb_array_elements(p_items) loop
      if jsonb_typeof(x)<>'object' or not coalesce((x->>'productId') ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',false)
        or jsonb_typeof(x->'quantity') is distinct from 'number' or not coalesce((x->>'quantity') ~ '^[1-9][0-9]?$' ,false)
        or jsonb_typeof(x->'priceCents') is distinct from 'number' or not coalesce((x->>'priceCents') ~ '^[1-9][0-9]{0,9}$',false)
        then raise exception 'Invalid cart item' using errcode='22023'; end if;
      if (x->>'priceCents')::bigint>1000000000 then raise exception 'Invalid price' using errcode='22023'; end if;
    end loop;
    select jsonb_agg(jsonb_build_object('productId',(v->>'productId')::uuid,'quantity',(v->>'quantity')::integer,
      'priceCents',(v->>'priceCents')::bigint) order by (v->>'productId')::uuid) into normalized from jsonb_array_elements(p_items) v;
    if (select count(distinct (v->>'productId')::uuid) from jsonb_array_elements(normalized) v)<>jsonb_array_length(normalized)
      then raise exception 'Duplicate product' using errcode='22023'; end if;
    -- Same request cannot create duplicate orders even if its first HTTP response was lost.
    perform pg_advisory_xact_lock(hashtextextended(p_clinic_id::text||':'||a.id::text||':'||p_request_id::text,0));
    select * into r from public.store_orders o where o.clinic_id=p_clinic_id and o.client_id=a.id and o.request_id=p_request_id;
    if found then
      if r.request_items<>normalized then raise exception 'Request already used for another cart' using errcode='PT409'; end if;
      return public.m13_order_projection(r,false);
    end if;
    total:=0;
    -- Deterministic product row lock order prevents double sales and inter-order deadlocks.
    for line in select (v->>'productId')::uuid as product_id,(v->>'quantity')::integer as quantity,
      (v->>'priceCents')::bigint as price_cents from jsonb_array_elements(normalized) v order by 1 loop
      select * into prod from public.store_products p where p.id=line.product_id and p.clinic_id=p_clinic_id for update;
      if not found or not prod.published or prod.stock<line.quantity or prod.price_cents<>line.price_cents
        then raise exception 'Product unavailable, changed price or insufficient stock' using errcode='PT409'; end if;
      total:=total+prod.price_cents*line.quantity;
    end loop;
    select coalesce(nullif(btrim(cp.full_name),''),a.email) into label from public.clinic_client_profiles cp
      where cp.clinic_id=p_clinic_id and cp.user_id=a.id;
    insert into public.store_orders(clinic_id,client_id,request_id,request_items,client_name,client_email,total_cents)
      values(p_clinic_id,a.id,p_request_id,normalized,coalesce(label,a.email),a.email,total) returning * into r;
    for line in select (v->>'productId')::uuid as product_id,(v->>'quantity')::integer as quantity from jsonb_array_elements(normalized) v order by 1 loop
      update public.store_products set stock=stock-line.quantity,revision=revision+1,updated_at=now()
        where id=line.product_id and clinic_id=p_clinic_id returning * into prod;
      insert into public.store_order_items(order_id,product_id,name,unit_price_cents,quantity)
        values(r.id,prod.id,prod.name,prod.price_cents,line.quantity);
    end loop;
    return public.m13_order_projection(r,false);
  end if;
  if p_action is distinct from 'transition' or p_order_id is null or p_status is null
    or p_status not in ('ready','completed','cancelled') then raise exception 'Invalid action' using errcode='22023'; end if;
  if not manage and p_status<>'cancelled' then raise exception 'Manager required' using errcode='42501'; end if;
  select * into r from public.store_orders o where o.id=p_order_id and o.clinic_id=p_clinic_id
    and (manage or o.client_id=a.id) for update;
  if not found then return null; end if;
  if r.status=p_status then return public.m13_order_projection(r,manage); end if;
  if not ((r.status='pending' and p_status='cancelled') or
    (manage and ((r.status='pending' and p_status='ready') or (r.status='ready' and p_status in ('completed','cancelled')))))
    then raise exception 'Invalid order transition' using errcode='PT409'; end if;
  if p_status='cancelled' then
    for line in select i.product_id,i.quantity from public.store_order_items i where i.order_id=r.id order by i.product_id loop
      update public.store_products set stock=stock+line.quantity,revision=revision+1,updated_at=now()
        where id=line.product_id and clinic_id=p_clinic_id and stock<=1000000-line.quantity;
      if not found then raise exception 'Stock restoration exceeds limit' using errcode='PT409'; end if;
    end loop;
  end if;
  update public.store_orders set status=p_status,updated_at=now() where id=r.id returning * into r;
  return public.m13_order_projection(r,manage);
end $$;
revoke all on function public.m13_orders(text,uuid,text,uuid,jsonb,uuid,text,integer,integer) from public,anon,authenticated;
grant execute on function public.m13_orders(text,uuid,text,uuid,jsonb,uuid,text,integer,integer) to authenticated;
notify pgrst,'reload schema';
commit;
