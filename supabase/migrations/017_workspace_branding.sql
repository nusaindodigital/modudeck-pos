-- MODUDECK workspace branding and business profile
begin;
alter table public.workspaces
  add column if not exists logo_url text,
  add column if not exists banner_url text,
  add column if not exists tagline text,
  add column if not exists business_type text not null default 'general'
    check (business_type in ('general','fnb','retail','tourism','service')),
  add column if not exists address text,
  add column if not exists phone text,
  add column if not exists primary_color text not null default '#166534',
  add column if not exists accent_color text not null default '#84cc16';
grant update (logo_url, banner_url, tagline, business_type, address, phone, primary_color, accent_color)
on public.workspaces to authenticated;
commit;
