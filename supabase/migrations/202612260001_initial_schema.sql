-- GZT Workbench: initial Supabase schema
-- Apply this file in Supabase SQL Editor while signed in as project owner.
-- No secrets or API keys belong in this file.

create extension if not exists pgcrypto;

create table if not exists public.organizations (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  created_at timestamptz not null default now()
);

create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  display_name text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.memberships (
  id uuid primary key default gen_random_uuid(),
  org_id uuid not null references public.organizations(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  role text not null check (role in ('owner','admin','manager','operator','purchasing','finance')),
  created_at timestamptz not null default now(),
  unique (org_id, user_id)
);

create table if not exists public.import_batches (
  id uuid primary key default gen_random_uuid(),
  org_id uuid not null references public.organizations(id) on delete cascade,
  source text not null default 'manual_csv',
  file_name text,
  row_count integer not null default 0,
  imported_by uuid references auth.users(id),
  created_at timestamptz not null default now()
);

create table if not exists public.inventory_snapshots (
  id uuid primary key default gen_random_uuid(),
  org_id uuid not null references public.organizations(id) on delete cascade,
  import_batch_id uuid references public.import_batches(id) on delete set null,
  snapshot_date date not null default current_date,
  marketplace text,
  warehouse text,
  sku text not null,
  asin text,
  product_name text,
  available_qty numeric(14,2) not null default 0,
  reserved_qty numeric(14,2) not null default 0,
  inbound_qty numeric(14,2) not null default 0,
  sales_7d numeric(14,2),
  sales_30d numeric(14,2),
  created_by uuid references auth.users(id),
  created_at timestamptz not null default now()
);

create index if not exists inventory_snapshots_org_date_idx
  on public.inventory_snapshots(org_id, snapshot_date desc);
create index if not exists inventory_snapshots_org_sku_idx
  on public.inventory_snapshots(org_id, sku);

create table if not exists public.sales_daily (
  id uuid primary key default gen_random_uuid(),
  org_id uuid not null references public.organizations(id) on delete cascade,
  sales_date date not null,
  marketplace text,
  currency text not null default 'USD',
  orders integer not null default 0,
  units numeric(14,2) not null default 0,
  revenue numeric(14,2) not null default 0,
  refunds numeric(14,2) not null default 0,
  ad_spend numeric(14,2) not null default 0,
  created_by uuid references auth.users(id),
  created_at timestamptz not null default now()
);

create index if not exists sales_daily_org_date_idx
  on public.sales_daily(org_id, sales_date desc);

create table if not exists public.profit_daily (
  id uuid primary key default gen_random_uuid(),
  org_id uuid not null references public.organizations(id) on delete cascade,
  profit_date date not null,
  marketplace text,
  currency text not null default 'USD',
  revenue numeric(14,2) not null default 0,
  product_cost numeric(14,2) not null default 0,
  fulfillment_cost numeric(14,2) not null default 0,
  ad_cost numeric(14,2) not null default 0,
  other_cost numeric(14,2) not null default 0,
  net_profit numeric(14,2) not null default 0,
  created_by uuid references auth.users(id),
  created_at timestamptz not null default now()
);

create index if not exists profit_daily_org_date_idx
  on public.profit_daily(org_id, profit_date desc);

create table if not exists public.audit_logs (
  id uuid primary key default gen_random_uuid(),
  org_id uuid not null references public.organizations(id) on delete cascade,
  actor_id uuid references auth.users(id),
  action text not null,
  table_name text,
  record_id uuid,
  details jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);

create or replace function public.is_org_member(target_org uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.memberships m
    where m.org_id = target_org and m.user_id = auth.uid()
  );
$$;

create or replace function public.has_org_role(target_org uuid, allowed_roles text[])
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.memberships m
    where m.org_id = target_org
      and m.user_id = auth.uid()
      and m.role = any(allowed_roles)
  );
$$;

revoke all on function public.is_org_member(uuid) from public;
revoke all on function public.has_org_role(uuid, text[]) from public;
grant execute on function public.is_org_member(uuid) to authenticated;
grant execute on function public.has_org_role(uuid, text[]) to authenticated;

alter table public.organizations enable row level security;
alter table public.profiles enable row level security;
alter table public.memberships enable row level security;
alter table public.import_batches enable row level security;
alter table public.inventory_snapshots enable row level security;
alter table public.sales_daily enable row level security;
alter table public.profit_daily enable row level security;
alter table public.audit_logs enable row level security;

drop policy if exists "members read their organizations" on public.organizations;
create policy "members read their organizations"
on public.organizations for select to authenticated
using (public.is_org_member(id));

drop policy if exists "users read own profile" on public.profiles;
create policy "users read own profile"
on public.profiles for select to authenticated
using (id = auth.uid());

drop policy if exists "users update own profile" on public.profiles;
create policy "users update own profile"
on public.profiles for update to authenticated
using (id = (select auth.uid())) with check (id = (select auth.uid()));

-- Only allow a signed-in user to edit their display name, never their account ID.
revoke update on public.profiles from anon, authenticated;
grant update (display_name) on public.profiles to authenticated;

drop policy if exists "members read own membership" on public.memberships;
create policy "members read own membership"
on public.memberships for select to authenticated
using (user_id = auth.uid());

drop policy if exists "admins read org memberships" on public.memberships;
create policy "admins read org memberships"
on public.memberships for select to authenticated
using (public.has_org_role(org_id, array['owner','admin']));

drop policy if exists "members read import batches" on public.import_batches;
create policy "members read import batches"
on public.import_batches for select to authenticated
using (public.is_org_member(org_id));

drop policy if exists "operators create import batches" on public.import_batches;
create policy "operators create import batches"
on public.import_batches for insert to authenticated
with check (public.has_org_role(org_id, array['owner','admin','operator','purchasing']));

drop policy if exists "members read inventory" on public.inventory_snapshots;
create policy "members read inventory"
on public.inventory_snapshots for select to authenticated
using (public.is_org_member(org_id));

drop policy if exists "authorized roles insert inventory" on public.inventory_snapshots;
create policy "authorized roles insert inventory"
on public.inventory_snapshots for insert to authenticated
with check (public.has_org_role(org_id, array['owner','admin','operator','purchasing']));

drop policy if exists "authorized roles update inventory" on public.inventory_snapshots;
create policy "authorized roles update inventory"
on public.inventory_snapshots for update to authenticated
using (public.has_org_role(org_id, array['owner','admin','operator','purchasing']))
with check (public.has_org_role(org_id, array['owner','admin','operator','purchasing']));

drop policy if exists "members read sales" on public.sales_daily;
create policy "members read sales"
on public.sales_daily for select to authenticated
using (public.is_org_member(org_id));

drop policy if exists "operators manage sales" on public.sales_daily;
create policy "operators manage sales"
on public.sales_daily for all to authenticated
using (public.has_org_role(org_id, array['owner','admin','operator']))
with check (public.has_org_role(org_id, array['owner','admin','operator']));

drop policy if exists "finance roles read profit" on public.profit_daily;
create policy "finance roles read profit"
on public.profit_daily for select to authenticated
using (public.has_org_role(org_id, array['owner','admin','manager','finance']));

drop policy if exists "finance roles manage profit" on public.profit_daily;
create policy "finance roles manage profit"
on public.profit_daily for all to authenticated
using (public.has_org_role(org_id, array['owner','admin','finance']))
with check (public.has_org_role(org_id, array['owner','admin','finance']));

drop policy if exists "admins read audit logs" on public.audit_logs;
create policy "admins read audit logs"
on public.audit_logs for select to authenticated
using (public.has_org_role(org_id, array['owner','admin']));


-- Create a profile automatically whenever a user signs up.
create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.profiles (id, display_name)
  values (
    new.id,
    coalesce(new.raw_user_meta_data ->> 'full_name', new.email)
  )
  on conflict (id) do nothing;
  return new;
end;
$$;

revoke all on function public.handle_new_user() from public;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function public.handle_new_user();

-- Explicit API privileges; row-level security policies above still control each row.
grant usage on schema public to authenticated;
grant select on public.organizations, public.profiles, public.memberships,
  public.import_batches, public.inventory_snapshots, public.sales_daily,
  public.profit_daily, public.audit_logs to authenticated;
grant insert on public.import_batches, public.inventory_snapshots to authenticated;
grant update on public.inventory_snapshots to authenticated;
grant insert, update, delete on public.sales_daily, public.profit_daily to authenticated;
