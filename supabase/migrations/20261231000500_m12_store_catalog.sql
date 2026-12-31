-- M12: clinic-specific product catalog, without orders or payments.
begin;
create table public.store_products (
  id uuid primary key default gen_random_uuid(),
  clinic_id uuid not null references public.clinics(id) on delete restrict,
  name text not null check(char_length(btrim(name)) between 1 and 120),
  category text not null check(char_length(btrim(category)) between 1 and 80),
  description text not null default '' check(char_length(description)<=1000),
  price_cents bigint not null check(price_cents between 1 and 1000000000),
  stock integer not null check(stock between 0 and 1000000),
  published boolean not null default false,
  revision bigint not null default 1 check(revision>0),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index store_products_clinic_name_idx on public.store_products(clinic_id,lower(name),id);
alter table public.store_products enable row level security;
revoke all on public.store_products from public,anon,authenticated;

create function public.m12_product_projection(p public.store_products,p_manage boolean) returns jsonb
language sql stable security definer set search_path='' as $$
  select jsonb_build_object('id',p.id,'name',p.name,'category',p.category,'description',p.description,
    'priceCents',p.price_cents,'currency','ARS','available',p.stock>0)
    || case when p_manage then jsonb_build_object('stock',p.stock,'published',p.published,'revision',p.revision)
      else '{}'::jsonb end
$$;
revoke all on function public.m12_product_projection(public.store_products,boolean) from public,anon,authenticated;

create function public.m12_store(p_hostname text,p_clinic_id uuid,p_action text,
  p_product_id uuid default null,p_name text default null,p_category text default null,p_description text default null,
  p_price_cents bigint default null,p_stock integer default null,p_published boolean default null,
  p_revision bigint default null,p_query text default '',p_limit integer default 20,p_offset integer default 0) returns jsonb
language plpgsql security definer set search_path='' as $$
declare a record; role_name text; manage boolean; p public.store_products%rowtype; data jsonb; total bigint; q text;
begin
  select * into a from public.m03_actor();
  if not found then raise exception 'Verified active account required' using errcode='42501'; end if;
  if p_clinic_id is null then raise exception 'Clinic required' using errcode='22023'; end if;
  if p_hostname is not null and public.m09_host_clinic(p_hostname) is distinct from p_clinic_id then
    raise exception 'Clinic portal mismatch' using errcode='42501'; end if;
  -- Serialize edits against clinic deactivation; permissions always come from active DB membership.
  perform 1 from public.clinics where id=p_clinic_id and is_active for share;
  if not found then raise exception 'Active clinic required' using errcode='42501'; end if;
  role_name:=public.m07_role(p_clinic_id,a.id);
  manage:=coalesce(role_name in ('owner','manager'),false);
  if not manage and (role_name is distinct from 'client' or p_hostname is null) then
    raise exception 'Catalog access denied' using errcode='42501'; end if;
  if p_action='list' then
    q:=coalesce(btrim(p_query),'');
    if char_length(q)>100 or p_limit is null or p_limit not between 1 and 100 or p_offset is null or p_offset not between 0 and 100000
      then raise exception 'Invalid pagination' using errcode='22023'; end if;
    -- Literal substring match: no wildcard interpretation of user input.
    select count(*) into total from public.store_products x
      where x.clinic_id=p_clinic_id and (manage or x.published)
      and (q='' or position(lower(q) in lower(x.name))>0 or position(lower(q) in lower(x.category))>0);
    select coalesce(jsonb_agg(public.m12_product_projection(paged.product,manage) order by paged.sort_name,paged.id),'[]'::jsonb) into data
      from (select x as product,lower(x.name) as sort_name,x.id from public.store_products x where x.clinic_id=p_clinic_id and (manage or x.published)
        and (q='' or position(lower(q) in lower(x.name))>0 or position(lower(q) in lower(x.category))>0)
        order by lower(x.name),x.id limit p_limit offset p_offset) paged;
    return jsonb_build_object('items',data,'total',total,'limit',p_limit,'offset',p_offset);
  end if;
  if not manage then raise exception 'Catalog manager required' using errcode='42501'; end if;
  if p_action not in ('create','update') or p_action is null then raise exception 'Invalid action' using errcode='22023'; end if;
  p_name:=btrim(p_name); p_category:=btrim(p_category); p_description:=coalesce(btrim(p_description),'');
  if p_name is null or char_length(p_name) not between 1 and 120 or p_category is null or char_length(p_category) not between 1 and 80
    or char_length(p_description)>1000 or p_price_cents is null or p_price_cents not between 1 and 1000000000
    or p_stock is null or p_stock not between 0 and 1000000 or p_published is null
    then raise exception 'Invalid product' using errcode='22023'; end if;
  if p_action='create' then
    if p_product_id is not null or p_revision is not null then raise exception 'Invalid new product' using errcode='22023'; end if;
    insert into public.store_products(clinic_id,name,category,description,price_cents,stock,published)
      values(p_clinic_id,p_name,p_category,p_description,p_price_cents,p_stock,p_published) returning * into p;
  else
    select * into p from public.store_products where id=p_product_id and clinic_id=p_clinic_id for update;
    if not found then return null; end if;
    if p_revision is distinct from p.revision then raise exception 'Product revision changed' using errcode='PT409'; end if;
    update public.store_products set name=p_name,category=p_category,description=p_description,price_cents=p_price_cents,
      stock=p_stock,published=p_published,revision=revision+1,updated_at=now()
      where id=p.id returning * into p;
  end if;
  return public.m12_product_projection(p,true);
end $$;
revoke all on function public.m12_store(text,uuid,text,uuid,text,text,text,bigint,integer,boolean,bigint,text,integer,integer) from public,anon,authenticated;
grant execute on function public.m12_store(text,uuid,text,uuid,text,text,text,bigint,integer,boolean,bigint,text,integer,integer) to authenticated;
notify pgrst,'reload schema';
commit;
