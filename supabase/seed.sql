-- Deterministic disposable CI identity fixtures.
-- This seed is executed only by Supabase CLI against the ephemeral local CI database.
-- Bypass application membership triggers for fixture bootstrap; never used in production.
begin;

alter table auth.users disable trigger on_auth_user_created_modudeck;
alter table public.memberships disable trigger guard_workspace_membership_changes;

insert into auth.users (
  id, aud, role, email, encrypted_password, email_confirmed_at,
  raw_app_meta_data, raw_user_meta_data, created_at, updated_at
) values
(
  '10000000-0000-4000-8000-000000000001',
  'authenticated', 'authenticated', 'ci-owner@modudeck.test', '',
  now(), '{"provider":"email","providers":["email"]}'::jsonb,
  '{"full_name":"CI Owner","store_name":"MODUDECK CI Workspace"}'::jsonb,
  now(), now()
),
(
  '10000000-0000-4000-8000-000000000002',
  'authenticated', 'authenticated', 'ci-hrd@modudeck.test', '',
  now(), '{"provider":"email","providers":["email"]}'::jsonb,
  '{"full_name":"CI HRD"}'::jsonb, now(), now()
),
(
  '10000000-0000-4000-8000-000000000003',
  'authenticated', 'authenticated', 'ci-finance@modudeck.test', '',
  now(), '{"provider":"email","providers":["email"]}'::jsonb,
  '{"full_name":"CI Finance"}'::jsonb, now(), now()
)
on conflict (id) do nothing;

insert into public.profiles(id, full_name)
values
  ('10000000-0000-4000-8000-000000000001','CI Owner'),
  ('10000000-0000-4000-8000-000000000002','CI HRD'),
  ('10000000-0000-4000-8000-000000000003','CI Finance')
on conflict (id) do update set full_name=excluded.full_name, updated_at=now();

insert into public.workspaces(id, name, slug)
values (
  '20000000-0000-4000-8000-000000000001',
  'MODUDECK CI Workspace',
  'modudeck-ci-workspace-10000000'
)
on conflict (id) do nothing;

insert into public.memberships(workspace_id, user_id, role)
values
  ('20000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000001','owner'),
  ('20000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000002','cashier'),
  ('20000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000003','warehouse')
on conflict (workspace_id, user_id) do nothing;

alter table public.memberships enable trigger guard_workspace_membership_changes;
alter table auth.users enable trigger on_auth_user_created_modudeck;

commit;
