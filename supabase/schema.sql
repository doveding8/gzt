-- Smart Business Workspace: initial Supabase schema
-- Run this in Supabase SQL Editor. Never put service_role keys in browser code.

create extension if not exists pgcrypto;

do $$ begin
  create type public.workspace_role as enum ('admin', 'manager', 'operator', 'procurement', 'finance');
exception when duplicate_object then null;
end $$;

create table if not exists public.profiles (
  user_id uuid primary key references auth.users(id) on delete cascade,
  display_name text,
  role public.workspace_role not null default 'operator',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.business_records (
  id uuid primary key default gen_random_uuid(),
  module text not null check (module in ('sales','profit','goals','operations','advertising','products','procurement','finance','collaboration')),
  record_date date not null default current_date,
  title text not null,
  payload jsonb not null default '{}'::jsonb,
  created_by uuid not null default auth.uid() references auth.users(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.inventory_snapshots (
  id uuid primary key default gen_random_uuid(),
  sku text not null,
  asin text,
  product_name text,
  marketplace text,
  warehouse text,
  available_qty numeric not null default 0,
  reserved_qty numeric not null default 0,
  inbound_qty numeric not null default 0,
  sales_30d numeric not null default 0,
  snapshot_date date not null default current_date,
  source text not null default 'manual_csv',
  created_by uuid not null default auth.uid() references auth.users(id),
  created_at timestamptz not null default now()
);

create table if not exists public.audit_logs (
  id bigint generated always as identity primary key,
  table_name text not null,
  record_id uuid,
  operation text not null,
  changed_by uuid default auth.uid(),
  changed_at timestamptz not null default now(),
  old_data jsonb,
  new_data jsonb
);

create index if not exists business_records_module_date_idx on public.business_records(module, record_date desc);
create index if not exists inventory_snapshots_sku_date_idx on public.inventory_snapshots(sku, snapshot_date desc);
create index if not exists audit_logs_changed_at_idx on public.audit_logs(changed_at desc);

create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.profiles(user_id, display_name, role)
  values (new.id, coalesce(new.raw_user_meta_data ->> 'display_name', split_part(new.email, '@', 1)), 'operator')
  on conflict (user_id) do nothing;
  return new;
end;
$$;

drop trigger if exists on_auth_user_created_workspace on auth.users;
create trigger on_auth_user_created_workspace
after insert on auth.users
for each row execute procedure public.handle_new_user();

create or replace function public.current_workspace_role()
returns public.workspace_role
language sql
stable
security definer
set search_path = ''
as $$
  select role from public.profiles where user_id = (select auth.uid())
$$;

create or replace function public.can_access_module(target_module text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select case public.current_workspace_role()
    when 'admin' then true
    when 'manager' then true
    when 'operator' then target_module in ('sales','operations','advertising','products','goals','collaboration')
    when 'procurement' then target_module in ('procurement','products','collaboration')
    when 'finance' then target_module in ('sales','profit','finance','goals','collaboration')
    else false
  end
$$;

alter table public.profiles enable row level security;
alter table public.business_records enable row level security;
alter table public.inventory_snapshots enable row level security;
alter table public.audit_logs enable row level security;

drop policy if exists "profiles_read_self_or_admin" on public.profiles;
create policy "profiles_read_self_or_admin" on public.profiles
for select to authenticated
using (user_id = (select auth.uid()) or public.current_workspace_role() = 'admin');

drop policy if exists "profiles_update_self_name_only" on public.profiles;
drop policy if exists "profiles_update_admin_only" on public.profiles;
create policy "profiles_update_admin_only" on public.profiles
for update to authenticated
using (public.current_workspace_role() = 'admin')
with check (public.current_workspace_role() = 'admin');

drop policy if exists "business_records_read_by_role" on public.business_records;
create policy "business_records_read_by_role" on public.business_records
for select to authenticated
using (public.can_access_module(module));

drop policy if exists "business_records_insert_by_role" on public.business_records;
create policy "business_records_insert_by_role" on public.business_records
for insert to authenticated
with check (created_by = (select auth.uid()) and public.can_access_module(module));

drop policy if exists "business_records_update_by_role" on public.business_records;
create policy "business_records_update_by_role" on public.business_records
for update to authenticated
using (public.current_workspace_role() in ('admin','manager') or (created_by = (select auth.uid()) and public.can_access_module(module)))
with check (public.can_access_module(module));

drop policy if exists "business_records_delete_admin_manager" on public.business_records;
create policy "business_records_delete_admin_manager" on public.business_records
for delete to authenticated
using (public.current_workspace_role() in ('admin','manager'));

drop policy if exists "inventory_read_roles" on public.inventory_snapshots;
create policy "inventory_read_roles" on public.inventory_snapshots
for select to authenticated
using (public.current_workspace_role() in ('admin','manager','operator','procurement','finance'));

drop policy if exists "inventory_insert_roles" on public.inventory_snapshots;
create policy "inventory_insert_roles" on public.inventory_snapshots
for insert to authenticated
with check (created_by = (select auth.uid()) and public.current_workspace_role() in ('admin','manager','operator','procurement'));

drop policy if exists "inventory_update_roles" on public.inventory_snapshots;
create policy "inventory_update_roles" on public.inventory_snapshots
for update to authenticated
using (public.current_workspace_role() in ('admin','manager','operator','procurement'))
with check (public.current_workspace_role() in ('admin','manager','operator','procurement'));

drop policy if exists "inventory_delete_admin_manager" on public.inventory_snapshots;
create policy "inventory_delete_admin_manager" on public.inventory_snapshots
for delete to authenticated
using (public.current_workspace_role() in ('admin','manager'));

drop policy if exists "audit_read_admin_manager" on public.audit_logs;
create policy "audit_read_admin_manager" on public.audit_logs
for select to authenticated
using (public.current_workspace_role() in ('admin','manager'));

create or replace function public.log_business_record_change()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.audit_logs(table_name, record_id, operation, changed_by, old_data, new_data)
  values (
    'business_records',
    coalesce(new.id, old.id),
    tg_op,
    auth.uid(),
    case when tg_op in ('UPDATE','DELETE') then to_jsonb(old) else null end,
    case when tg_op in ('INSERT','UPDATE') then to_jsonb(new) else null end
  );
  return coalesce(new, old);
end;
$$;

drop trigger if exists business_records_audit on public.business_records;
create trigger business_records_audit
after insert or update or delete on public.business_records
for each row execute procedure public.log_business_record_change();

grant usage on schema public to authenticated;
grant select, update on public.profiles to authenticated;
grant select, insert, update, delete on public.business_records to authenticated;
grant select, insert, update, delete on public.inventory_snapshots to authenticated;
grant select on public.audit_logs to authenticated;

-- First registered user is NOT automatically an admin.
-- After creating your account, promote it manually in SQL Editor:
-- update public.profiles set role = 'admin' where user_id = (select id from auth.users where email = 'YOUR_EMAIL');
