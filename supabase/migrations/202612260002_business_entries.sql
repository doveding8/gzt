-- Cloud-backed daily business entries for GZT.
-- Run once in Supabase SQL Editor after signing in as project owner.

create table if not exists public.business_entries (
  id uuid primary key default gen_random_uuid(),
  org_id uuid not null references public.organizations(id) on delete cascade,
  legacy_id text,
  entry_date date not null,
  store_name text not null,
  sales_amount numeric(14,2) not null default 0 check (sales_amount >= 0),
  order_count integer not null default 0 check (order_count >= 0),
  expenses numeric(14,2) not null default 0 check (expenses >= 0),
  note text,
  created_by uuid not null default auth.uid() references auth.users(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint business_entries_org_legacy_unique unique (org_id, legacy_id)
);

create index if not exists business_entries_org_date_idx
  on public.business_entries(org_id, entry_date desc);

alter table public.business_entries enable row level security;

drop policy if exists "members read business entries" on public.business_entries;
create policy "members read business entries"
on public.business_entries for select to authenticated
using (public.is_org_member(org_id));

drop policy if exists "authorized roles insert business entries" on public.business_entries;
create policy "authorized roles insert business entries"
on public.business_entries for insert to authenticated
with check (
  created_by = (select auth.uid())
  and public.has_org_role(org_id, array['owner','admin','operator'])
);

drop policy if exists "authorized roles update business entries" on public.business_entries;
create policy "authorized roles update business entries"
on public.business_entries for update to authenticated
using (public.has_org_role(org_id, array['owner','admin','operator']))
with check (public.has_org_role(org_id, array['owner','admin','operator']));

drop policy if exists "authorized roles delete business entries" on public.business_entries;
create policy "authorized roles delete business entries"
on public.business_entries for delete to authenticated
using (public.has_org_role(org_id, array['owner','admin','operator']));

grant select, insert, update, delete on public.business_entries to authenticated;
