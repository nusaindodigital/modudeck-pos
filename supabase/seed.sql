-- Deterministic disposable CI identity fixtures.
-- Supabase CLI executes this only against the ephemeral local CI database.
begin;

-- auth.role() reads the JWT claims JSON. Mark fixture bootstrap as trusted
-- service-role work so the membership guard accepts trigger-created memberships.
select set_config('request.jwt.claims','{"role":"service_role","sub":""}',true);
select set_config('request.jwt.claim.role','service_role',true);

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

do $seed$
declare
  workspace_id uuid;
begin
  select id into workspace_id
  from public.workspaces
  where slug = 'modudeck-ci-workspace-10000000'
  limit 1;

  if workspace_id is null then
    raise exception 'CI seed failed: owner trigger did not create the workspace.';
  end if;

  insert into public.memberships(workspace_id,user_id,role)
  values
    (workspace_id,'10000000-0000-4000-8000-000000000002','cashier'),
    (workspace_id,'10000000-0000-4000-8000-000000000003','warehouse')
  on conflict (workspace_id,user_id) do nothing;
end;
$seed$;

commit;
