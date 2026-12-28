-- MODUDECK POS: initial multi-tenant foundation
-- Run in a NEW Supabase project. Never expose a service_role key in the browser.

create extension if not exists pgcrypto;

create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  full_name text not null default '',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create table if not exists public.workspaces (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  slug text not null unique,
  created_at timestamptz not null default now()
);
create table if not exists public.memberships (
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references public.workspaces(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  role text not null check (role in ('owner','admin','cashier','warehouse')),
  created_at timestamptz not null default now(),
  unique (workspace_id,user_id)
);
create index if not exists memberships_user_id_idx on public.memberships(user_id);
create index if not exists memberships_workspace_id_idx on public.memberships(workspace_id);

create or replace function public.make_workspace_slug(input text)
returns text language sql immutable set search_path = ''
as $$ select trim(both '-' from regexp_replace(lower(coalesce(input,'')), '[^a-z0-9]+', '-', 'g')) $$;

create or replace function public.handle_new_user()
returns trigger language plpgsql security definer set search_path = ''
as $$
declare
  owner_name text;
  store_name text;
  base_slug text;
  workspace_slug text;
  new_workspace_id uuid;
begin
  owner_name := coalesce(new.raw_user_meta_data ->> 'full_name', '');
  store_name := coalesce(new.raw_user_meta_data ->> 'store_name', '');
  insert into public.profiles(id,full_name)
  values(new.id,owner_name)
  on conflict(id) do update set full_name=excluded.full_name,updated_at=now();

  if store_name <> '' then
    base_slug := public.make_workspace_slug(store_name);
    if base_slug = '' then base_slug := 'toko'; end if;
    workspace_slug := left(base_slug,45) || '-' || left(replace(new.id::text,'-',''),8);
    insert into public.workspaces(name,slug) values(store_name,workspace_slug)
    returning id into new_workspace_id;
    insert into public.memberships(workspace_id,user_id,role)
    values(new_workspace_id,new.id,'owner');
  end if;
  return new;
end;
$$;

drop trigger if exists on_auth_user_created_modudeck on auth.users;
create trigger on_auth_user_created_modudeck after insert on auth.users
for each row execute procedure public.handle_new_user();

create or replace function public.is_workspace_member(target_workspace uuid)
returns boolean language sql stable security definer set search_path = ''
as $$ select exists(select 1 from public.memberships m where m.workspace_id=target_workspace and m.user_id=auth.uid()) $$;

create or replace function public.is_workspace_admin(target_workspace uuid)
returns boolean language sql stable security definer set search_path = ''
as $$ select exists(select 1 from public.memberships m where m.workspace_id=target_workspace and m.user_id=auth.uid() and m.role in ('owner','admin')) $$;

alter table public.profiles enable row level security;
alter table public.workspaces enable row level security;
alter table public.memberships enable row level security;

drop policy if exists "Users can read own profile" on public.profiles;
create policy "Users can read own profile" on public.profiles for select to authenticated using(id=auth.uid());
drop policy if exists "Users can update own profile" on public.profiles;
create policy "Users can update own profile" on public.profiles for update to authenticated using(id=auth.uid()) with check(id=auth.uid());

drop policy if exists "Members can read their workspaces" on public.workspaces;
create policy "Members can read their workspaces" on public.workspaces for select to authenticated using(public.is_workspace_member(id));
drop policy if exists "Owners and admins can update workspace" on public.workspaces;
create policy "Owners and admins can update workspace" on public.workspaces for update to authenticated using(public.is_workspace_admin(id)) with check(public.is_workspace_admin(id));

drop policy if exists "Members can read workspace memberships" on public.memberships;
create policy "Members can read workspace memberships" on public.memberships for select to authenticated using(public.is_workspace_member(workspace_id));
drop policy if exists "Owners and admins can add memberships" on public.memberships;
create policy "Owners and admins can add memberships" on public.memberships for insert to authenticated with check(public.is_workspace_admin(workspace_id));
drop policy if exists "Owners and admins can update memberships" on public.memberships;
create policy "Owners and admins can update memberships" on public.memberships for update to authenticated using(public.is_workspace_admin(workspace_id)) with check(public.is_workspace_admin(workspace_id));
drop policy if exists "Owners and admins can remove memberships" on public.memberships;
create policy "Owners and admins can remove memberships" on public.memberships for delete to authenticated using(public.is_workspace_admin(workspace_id));

grant usage on schema public to authenticated;
grant select,update on public.profiles to authenticated;
grant select,update on public.workspaces to authenticated;
grant select,insert,update,delete on public.memberships to authenticated;
