-- M06: append-only clinical history. Separate internal notes and family-facing summaries.
begin;
create table public.clinical_records (
  id uuid primary key default gen_random_uuid(),
  clinic_id uuid not null,
  pet_id uuid not null,
  author_id uuid not null references auth.users(id) on delete restrict,
  author_name text not null,
  clinic_name text not null,
  kind text not null check (kind in ('consultation','vaccination','treatment','correction')),
  occurred_on date not null,
  title text not null check (char_length(btrim(title)) between 1 and 120),
  family_summary text not null check (char_length(btrim(family_summary)) between 1 and 4000),
  internal_note text check (internal_note is null or char_length(btrim(internal_note)) between 1 and 8000),
  follow_up_on date check (follow_up_on is null or follow_up_on >= occurred_on),
  created_at timestamptz not null default now(),
  foreign key (clinic_id,pet_id) references public.clinic_pets(clinic_id,pet_id) on delete restrict
);
create index clinical_records_pet_idx on public.clinical_records(pet_id,occurred_on desc,created_at desc,id);
create index clinical_records_clinic_idx on public.clinical_records(clinic_id,pet_id,occurred_on desc,created_at desc,id);
alter table public.clinical_records enable row level security;
revoke all on public.clinical_records from public,anon,authenticated;

create function public.m06_projection(r public.clinical_records,p_staff boolean) returns jsonb
language sql stable security definer set search_path='' as $$
  select jsonb_build_object('id',r.id,'clinicId',r.clinic_id,'clinicName',r.clinic_name,
    'authorName',r.author_name,'kind',r.kind,'occurredOn',r.occurred_on,'title',r.title,
    'familySummary',r.family_summary,'followUpOn',r.follow_up_on,'createdAt',r.created_at)
    || case when p_staff then jsonb_build_object('authorId',r.author_id,'internalNote',r.internal_note) else '{}'::jsonb end
$$;
revoke all on function public.m06_projection(public.clinical_records,boolean) from public,anon,authenticated;

create function public.m06_history(p_pet_id uuid,p_clinic_id uuid default null,p_limit integer default 20,p_offset integer default 0)
returns jsonb language plpgsql security definer set search_path='' as $$
declare a record; result jsonb; total bigint;
begin
  select * into a from public.m03_actor();
  if not found then raise exception 'Verified active account required' using errcode='42501'; end if;
  if p_limit is null or p_limit not between 1 and 100 or p_offset is null or p_offset not between 0 and 100000
    then raise exception 'Invalid pagination' using errcode='22023'; end if;
  if p_clinic_id is null then
    -- Family keeps published history even after unlinking or clinic suspension.
    if not exists(select 1 from public.pets p where p.id=p_pet_id and p.owner_id=a.id and p.is_active) then return null; end if;
  else
    if not exists(select 1 from public.clinic_memberships m join public.clinics c on c.id=m.clinic_id
      where m.clinic_id=p_clinic_id and m.user_id=a.id and m.is_active and c.is_active and m.role in ('owner','veterinarian'))
      then raise exception 'Clinical staff required' using errcode='42501'; end if;
    -- Reuse M05's live patient authorization; no independent relaxation.
    if public.m05_patients(p_clinic_id,p_pet_id) is null then return null; end if;
  end if;
  select count(*) into total from public.clinical_records r where r.pet_id=p_pet_id and (p_clinic_id is null or r.clinic_id=p_clinic_id);
  select coalesce(jsonb_agg(public.m06_projection(t.r,p_clinic_id is not null) order by t.occurred_on desc,t.created_at desc,t.id),'[]'::jsonb)
    into result from (select r as r,r.occurred_on,r.created_at,r.id from public.clinical_records r
      where r.pet_id=p_pet_id and (p_clinic_id is null or r.clinic_id=p_clinic_id)
      order by r.occurred_on desc,r.created_at desc,r.id limit p_limit offset p_offset) t;
  return jsonb_build_object('items',result,'total',total,'limit',p_limit,'offset',p_offset);
end;
$$;
revoke all on function public.m06_history(uuid,uuid,integer,integer) from public,anon,authenticated;
grant execute on function public.m06_history(uuid,uuid,integer,integer) to authenticated;

create function public.m06_record(p_clinic_id uuid,p_pet_id uuid,p_kind text,p_occurred_on date,
  p_title text,p_family_summary text,p_internal_note text default null,p_follow_up_on date default null)
returns jsonb language plpgsql security definer set search_path='' as $$
declare a record; r public.clinical_records%rowtype; clinic_label text; author_label text;
begin
  select * into a from public.m03_actor();
  if not found then raise exception 'Verified active account required' using errcode='42501'; end if;
  p_title:=nullif(btrim(p_title),''); p_family_summary:=nullif(btrim(p_family_summary),''); p_internal_note:=nullif(btrim(p_internal_note),'');
  if p_kind is null or p_kind not in ('consultation','vaccination','treatment','correction')
    or p_occurred_on is null or p_occurred_on < date '1900-01-01' or p_occurred_on>current_date
    or p_title is null or char_length(p_title)>120 or p_family_summary is null or char_length(p_family_summary)>4000
    or char_length(p_internal_note)>8000 or (p_follow_up_on is not null and (p_follow_up_on<p_occurred_on or p_follow_up_on>date '2100-12-31'))
    then raise exception 'Invalid clinical record' using errcode='22023'; end if;
  -- Lock clinic then pet, the same order as M05 link/unlink. Re-check live access.
  select c.name into clinic_label from public.clinics c where c.id=p_clinic_id and c.is_active for update;
  if not found then raise exception 'Clinical staff required' using errcode='42501'; end if;
  if not exists(select 1 from public.clinic_memberships m where m.clinic_id=p_clinic_id and m.user_id=a.id
    and m.is_active and m.role in ('owner','veterinarian')) then raise exception 'Clinical staff required' using errcode='42501'; end if;
  perform 1 from public.pets p where p.id=p_pet_id and p.is_active for update;
  if not found then return null; end if;
  if public.m05_patients(p_clinic_id,p_pet_id) is null then return null; end if;
  select coalesce(nullif(btrim(p.full_name),''),'Profesional sin nombre registrado') into author_label
    from public.profiles p where p.id=a.id;
  insert into public.clinical_records(clinic_id,pet_id,author_id,author_name,clinic_name,kind,occurred_on,title,family_summary,internal_note,follow_up_on)
    values(p_clinic_id,p_pet_id,a.id,coalesce(author_label,'Profesional sin nombre registrado'),clinic_label,p_kind,p_occurred_on,p_title,p_family_summary,p_internal_note,p_follow_up_on)
    returning * into r;
  return public.m06_projection(r,true);
end;
$$;
revoke all on function public.m06_record(uuid,uuid,text,date,text,text,text,date) from public,anon,authenticated;
grant execute on function public.m06_record(uuid,uuid,text,date,text,text,text,date) to authenticated;
notify pgrst,'reload schema';
commit;
