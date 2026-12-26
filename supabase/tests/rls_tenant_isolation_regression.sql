-- MODUDECK POS: non-member RLS isolation regression.
-- Requires migration 020. Uses a synthetic non-member JWT and rolls back all work.
-- Run only against the dedicated test database.

begin;

select id as test_workspace_id
from public.workspaces
order by created_at
limit 1
\gset

select set_config('request.jwt.claim.sub', gen_random_uuid()::text, true);
select set_config('request.jwt.claims',
  jsonb_build_object('sub', current_setting('request.jwt.claim.sub'), 'role', 'authenticated')::text, true);
select set_config('modudeck.test_workspace_id', :'test_workspace_id', true);

do $preflight$
begin
  if not exists (select 1 from public.workspaces where id = current_setting('modudeck.test_workspace_id')::uuid) then
    raise exception 'TEST BLOCKED: no workspace fixture exists.';
  end if;
  if has_table_privilege('authenticated','public.cash_shifts','UPDATE') then
    raise exception 'FAIL: authenticated still has direct UPDATE privilege on cash_shifts.';
  end if;
end
$preflight$;

set local role authenticated;

do $rls$
declare
  v_workspace uuid := current_setting('modudeck.test_workspace_id')::uuid;
  v_count bigint;
begin
  if (select count(*) from public.profiles) <> 0 then
    raise exception 'FAIL: non-member can read profiles.';
  end if;
  if (select count(*) from public.workspaces) <> 0 then
    raise exception 'FAIL: non-member can read workspaces.';
  end if;
  if (select count(*) from public.memberships) <> 0 then
    raise exception 'FAIL: non-member can read memberships.';
  end if;
  if (select count(*) from public.products where workspace_id=v_workspace) <> 0 then
    raise exception 'FAIL: non-member can read workspace products.';
  end if;
  if (select count(*) from public.sales where workspace_id=v_workspace) <> 0 then
    raise exception 'FAIL: non-member can read workspace sales.';
  end if;
  if (select count(*) from public.sale_items) <> 0 then
    raise exception 'FAIL: non-member can read sale items.';
  end if;
  if (select count(*) from public.cash_shifts where workspace_id=v_workspace) <> 0 then
    raise exception 'FAIL: non-member can read cash shifts.';
  end if;
  if (select count(*) from public.expenses where workspace_id=v_workspace) <> 0 then
    raise exception 'FAIL: non-member can read expenses.';
  end if;
  if (select count(*) from public.transaction_audit_log where workspace_id=v_workspace) <> 0 then
    raise exception 'FAIL: non-member can read transaction audit log.';
  end if;
  if (select count(*) from public.activity_audit_log where workspace_id=v_workspace) <> 0 then
    raise exception 'FAIL: non-member can read activity audit log.';
  end if;
  if (select count(*) from public.chart_of_accounts where workspace_id=v_workspace) <> 0 then
    raise exception 'FAIL: non-member can read chart of accounts.';
  end if;
  if (select count(*) from public.journal_entries where workspace_id=v_workspace) <> 0 then
    raise exception 'FAIL: non-member can read journal entries.';
  end if;
  if (select count(*) from public.journal_lines where workspace_id=v_workspace) <> 0 then
    raise exception 'FAIL: non-member can read journal lines.';
  end if;

  begin
    insert into public.products(workspace_id,name)
    values(v_workspace,'[TEST] unauthorized product');
    raise exception 'TEST_EXPECTED_DENIAL: non-member product insert unexpectedly succeeded.';
  exception
    when insufficient_privilege then null;
    when others then
      if sqlerrm like 'TEST_EXPECTED_DENIAL:%' then raise; end if;
      raise;
  end;

  raise notice 'PASS: non-member cannot read any tenant table or insert a product; direct shift UPDATE is revoked.';
end
$rls$;

rollback;
