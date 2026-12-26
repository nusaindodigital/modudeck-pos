-- MODUDECK POS: authenticated member cannot access another workspace by tampering workspace_id.
-- Creates a synthetic foreign tenant inside this transaction and rolls everything back.
-- Run only against the dedicated SUPABASE_TEST_DB_URL database after migrations 020 and 021.

begin;

do $fixture$
declare
  v_actor uuid;
  v_workspace uuid;
  v_product uuid;
  v_shift uuid;
begin
  select user_id into v_actor
  from public.memberships
  where role = 'owner'
  order by created_at nulls last
  limit 1;

  if v_actor is null then
    raise exception 'TEST BLOCKED: owner membership fixture is required.';
  end if;

  insert into public.workspaces(name, slug)
  values ('[TEST] Foreign tenant', 'test-foreign-' || replace(gen_random_uuid()::text, '-', ''))
  returning id into v_workspace;

  insert into public.products(workspace_id, name, sku, price, cost, stock, is_active)
  values (v_workspace, '[TEST] Foreign product', 'FOREIGN-' || replace(gen_random_uuid()::text, '-', ''), 100, 50, 3, true)
  returning id into v_product;

  insert into public.cash_shifts(workspace_id, opened_by, opening_cash, status)
  values (v_workspace, v_actor, 0, 'open')
  returning id into v_shift;

  perform set_config('modudeck.foreign_actor_id', v_actor::text, true);
  perform set_config('modudeck.foreign_workspace_id', v_workspace::text, true);
  perform set_config('modudeck.foreign_product_id', v_product::text, true);
  perform set_config('modudeck.foreign_shift_id', v_shift::text, true);
end
$fixture$;

select set_config('request.jwt.claim.sub', current_setting('modudeck.foreign_actor_id'), true);
select set_config('request.jwt.claims',
  jsonb_build_object('sub', current_setting('modudeck.foreign_actor_id'), 'role', 'authenticated')::text, true);

set local role authenticated;

do $isolation$
declare
  v_workspace uuid := current_setting('modudeck.foreign_workspace_id')::uuid;
  v_product uuid := current_setting('modudeck.foreign_product_id')::uuid;
  v_shift uuid := current_setting('modudeck.foreign_shift_id')::uuid;
  v_count bigint;
  v_error text;
begin
  if exists (select 1 from public.workspaces where id = v_workspace) then
    raise exception 'FAIL: member can read a foreign workspace by guessed UUID.';
  end if;
  if exists (select 1 from public.products where id = v_product or workspace_id = v_workspace) then
    raise exception 'FAIL: member can read foreign workspace products.';
  end if;
  if exists (select 1 from public.cash_shifts where id = v_shift or workspace_id = v_workspace) then
    raise exception 'FAIL: member can read foreign workspace shifts.';
  end if;
  if exists (select 1 from public.sales where workspace_id = v_workspace) then
    raise exception 'FAIL: member can read foreign workspace sales.';
  end if;
  if exists (select 1 from public.expenses where workspace_id = v_workspace) then
    raise exception 'FAIL: member can read foreign workspace expenses.';
  end if;
  if exists (select 1 from public.memberships where workspace_id = v_workspace) then
    raise exception 'FAIL: member can read foreign workspace memberships.';
  end if;
  if exists (select 1 from public.chart_of_accounts where workspace_id = v_workspace) then
    raise exception 'FAIL: member can read foreign workspace chart of accounts.';
  end if;
  if exists (select 1 from public.journal_entries where workspace_id = v_workspace) then
    raise exception 'FAIL: member can read foreign workspace journal entries.';
  end if;

  begin
    insert into public.products(workspace_id, name, price, cost, stock)
    values (v_workspace, '[TEST] Unauthorized cross-tenant write', 1, 0, 1);
    raise exception 'TEST_EXPECTED_DENIAL: foreign workspace product insert unexpectedly succeeded.';
  exception
    when insufficient_privilege then null;
    when others then
      if sqlerrm like 'TEST_EXPECTED_DENIAL:%' then raise; end if;
      raise;
  end;

  begin
    perform public.create_pos_sale(v_workspace, '[]'::jsonb, 0, 'cash', 0, v_shift);
    raise exception 'TEST_EXPECTED_DENIAL: foreign workspace checkout unexpectedly succeeded.';
  exception
    when others then
      v_error := sqlerrm;
      if v_error like 'TEST_EXPECTED_DENIAL:%' then raise; end if;
      if position('Akun tidak memiliki akses transaksi di toko ini' in v_error) = 0 then
        raise exception 'FAIL: foreign checkout rejection mismatch: %', v_error;
      end if;
  end;

  begin
    perform public.close_cash_shift(v_shift, 0, 'cross-tenant test');
    raise exception 'TEST_EXPECTED_DENIAL: foreign workspace shift close unexpectedly succeeded.';
  exception
    when others then
      v_error := sqlerrm;
      if v_error like 'TEST_EXPECTED_DENIAL:%' then raise; end if;
      if position('Hanya Owner, Admin, atau Kasir yang dapat menutup shift' in v_error) = 0 then
        raise exception 'FAIL: foreign shift-close rejection mismatch: %', v_error;
      end if;
  end;

  raise notice 'PASS: authenticated member cannot read or write a foreign tenant by changing workspace_id; checkout and shift-close RPCs reject the foreign workspace.';
end
$isolation$;

rollback;
