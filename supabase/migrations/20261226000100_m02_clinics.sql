-- M02: perfiles, veterinarias, asignaciones y profesionales
-- Aplicada manualmente en Supabase el 2026-12-26. No volver a ejecutar
-- contra ese proyecto. Antes de usar supabase db push, reconciliar el
-- historial de migraciones con el esquema ya aplicado.
begin;

create table public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  full_name text check (full_name is null or btrim(full_name) <> ''),
  phone text,
  is_active boolean not null default true,
  created_at timestamptz not null default now()
);

create table public.clinics (
  id uuid primary key default gen_random_uuid(),
  name text not null check (btrim(name) <> ''),
  address text not null check (btrim(address) <> ''),
  phone text,
  email text,
  logo_path text,
  deposit_amount numeric(12,2) not null default 0 check (deposit_amount >= 0),
  review_minutes integer not null default 30 check (review_minutes > 0),
  payment_minutes integer not null default 60 check (payment_minutes > 0),
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  constraint clinics_contact_required check (
    coalesce(btrim(phone), '') <> '' or coalesce(btrim(email), '') <> ''
  )
);

create table public.clinic_memberships (
  clinic_id uuid not null references public.clinics(id) on delete restrict,
  user_id uuid not null references public.profiles(id) on delete restrict,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  primary key (clinic_id, user_id)
);
create index clinic_memberships_user_idx on public.clinic_memberships(user_id);
-- El MVP permite un operador activo por clínica; un operador puede tener varias clínicas.
create unique index clinic_memberships_one_active_operator_idx
  on public.clinic_memberships(clinic_id) where is_active;

create table public.veterinarians (
  id uuid primary key default gen_random_uuid(),
  clinic_id uuid not null references public.clinics(id) on delete restrict,
  full_name text not null check (btrim(full_name) <> ''),
  attendance_type text not null check (attendance_type in ('in-person', 'virtual', 'both')),
  is_active boolean not null default true,
  created_at timestamptz not null default now()
);
create index veterinarians_clinic_idx on public.veterinarians(clinic_id);

-- Conservar el control de acceso en el futuro backend .NET.
-- Sin políticas de Data API ni acceso directo desde el navegador hasta definir autorización.
alter table public.profiles enable row level security;
alter table public.clinics enable row level security;
alter table public.clinic_memberships enable row level security;
alter table public.veterinarians enable row level security;
revoke all on table public.profiles, public.clinics, public.clinic_memberships, public.veterinarians from public, anon, authenticated;

-- Un perfil mínimo para cuentas existentes, sin alterar credenciales ni roles de Auth.
insert into public.profiles (id) select id from auth.users on conflict (id) do nothing;

commit;
