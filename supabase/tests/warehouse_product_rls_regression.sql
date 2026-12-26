-- MODUDECK POS: Warehouse product RLS regression.
-- Confirms Warehouse can read catalog rows but cannot INSERT, UPDATE, or DELETE.
-- Uses an existing Warehouse membership/product fixture; all work is rolled back.
-- Dedicated test database only.

begin;

do $fixture$
declare
  v_workspace uuid;
  v_warehouse uuid;
  v_product uuid;
begin
  select m.workspace_id, m.user_id, p.id
    into v_workspace, v_warehouse, v_product
  from public.memberships m
  join public.products p on p.workspace_id = m.workspace_id
  where m.role = 'warehouse'
  order by p.created_at
  limit 1;

  if v_workspace is null or v_warehouse is null or v_product is null then
    raise exception 'TEST BLOCKED: a Warehouse membership and product fixture are required.';
  end if;

  perform set_config('modudeck.test_workspace_id', v_workspace::text, true);
  perform set_config('modudeck.test_warehouse_id', v_warehouse::text, true);
  perform set_config('modudeck.test_product_id', v_product::text, true);
end
$fixture$;

select set_config('request.jwt.claim.sub', current_setting('modudeck.test_warehouse_id'), true);
select set_config('request.jwt.claims',
  jsonb_build_object(
    'sub', current_setting('modudeck.test_warehouse_id'),
    'role', 'authenticated'
  )::text,
  true
);

set local role authenticated;

do $warehouse_rls$
declare
  v_workspace uuid := current_setting('modudeck.test_workspace_id')::uuid;
  v_product uuid := current_setting('modudeck.test_product_id')::uuid;
  v_count bigint;
  v_affected bigint;
begin
  select count(*) into v_count
  from public.products
  where id = v_product and workspace_id = v_workspace;

  if v_count <> 1 then
    raise exception 'FAIL: Warehouse must be able to read its workspace product.';
  end if;

  begin
    insert into public.products(workspace_id, name, price, cost, stock)
    values (v_workspace, '[TEST] Warehouse unauthorized insert', 1, 0, 1);
    raise exception 'TEST_EXPECTED_DENIAL: Warehouse inserted a product.';
  exception
    when insufficient_privilege then null;
    when others then
      if sqlerrm like 'TEST_EXPECTED_DENIAL:%' then raise; end if;
      raise;
  end;

  update public.products
  set name = '[TEST] Warehouse unauthorized update'
  where id = v_product and workspace_id = v_workspace;
  get diagnostics v_affected = row_count;

  if v_affected <> 0 then
    raise exception 'FAIL: Warehouse updated a product row.';
  end if;

  delete from public.products
  where id = v_product and workspace_id = v_workspace;
  get diagnostics v_affected = row_count;

  if v_affected <> 0 then
    raise exception 'FAIL: Warehouse deleted a product row.';
  end if;

  raise notice 'PASS: Warehouse can SELECT products; INSERT is denied; UPDATE and DELETE affect zero rows under RLS.';
end
$warehouse_rls$;

rollback;
