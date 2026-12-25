-- MODUDECK POS V1: product catalog
-- Run once in Supabase SQL Editor after the initial schema.sql.
create table if not exists public.products (
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references public.workspaces(id) on delete cascade,
  name text not null,
  sku text,
  category text,
  price numeric(14,2) not null default 0 check (price >= 0),
  cost numeric(14,2) not null default 0 check (cost >= 0),
  stock integer not null default 0 check (stock >= 0),
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists products_workspace_created_idx on public.products(workspace_id, created_at desc);
create unique index if not exists products_workspace_sku_unique on public.products(workspace_id, sku) where sku is not null and sku <> '';
alter table public.products enable row level security;
drop policy if exists "Members can read workspace products" on public.products;
create policy "Members can read workspace products" on public.products for select to authenticated using (public.is_workspace_member(workspace_id));
drop policy if exists "Owners and admins can insert workspace products" on public.products;
create policy "Owners and admins can insert workspace products" on public.products for insert to authenticated with check (public.is_workspace_admin(workspace_id));
drop policy if exists "Owners and admins can update workspace products" on public.products;
create policy "Owners and admins can update workspace products" on public.products for update to authenticated using (public.is_workspace_admin(workspace_id)) with check (public.is_workspace_admin(workspace_id));
drop policy if exists "Owners and admins can delete workspace products" on public.products;
create policy "Owners and admins can delete workspace products" on public.products for delete to authenticated using (public.is_workspace_admin(workspace_id));
grant select, insert, update, delete on public.products to authenticated;
