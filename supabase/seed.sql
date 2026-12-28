-- Deterministic disposable CI identity fixtures.
-- Supabase CLI executes this only against the ephemeral local CI database.
begin;

-- auth.role() reads the JWT claims JSON. Omit sub entirely so auth.uid()
-- remains NULL while the membership guard recognizes trusted service-role work.
select set_config('request.jwt.claims','{"role":"service_role"}',true);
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
  v_workspace_id uuid;
begin
  select id into v_workspace_id
  from public.workspaces
  where slug = 'modudeck-ci-workspace-10000000'
  limit 1;

  if v_workspace_id is null then
    raise exception 'CI seed failed: owner trigger did not create the workspace.';
  end if;

  insert into public.memberships(workspace_id,user_id,role)
  values
    (v_workspace_id,'10000000-0000-4000-8000-000000000002','cashier'),
    (v_workspace_id,'10000000-0000-4000-8000-000000000003','warehouse')
  on conflict (workspace_id,user_id) do nothing;

  -- Warehouse RLS regression requires a product in the same workspace.
  insert into public.products(workspace_id,name,sku,price,cost,stock)
  values (v_workspace_id,'CI Warehouse Read-Only Product','CI-WAREHOUSE-001',100,50,10)
  on conflict (workspace_id,sku) where sku is not null and sku <> '' do nothing;
end;
$seed$;

commit;
