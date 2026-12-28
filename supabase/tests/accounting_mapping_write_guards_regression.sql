-- MODUDECK POS 036: runtime enforcement for payment and expense account mapping writes.
-- Dedicated disposable test database only. All writes are rolled back.
begin;

do $mapping_guard_contract$
begin
  if not exists (
    select 1 from pg_trigger
    where tgrelid='public.accounting_payment_mappings'::regclass
      and tgname='accounting_payment_mapping_guard' and not tgisinternal
  ) then raise exception 'FAIL: payment mapping database guard is missing.'; end if;

  if not exists (
    select 1 from pg_trigger
    where tgrelid='public.accounting_expense_mappings'::regclass
      and tgname='accounting_expense_mapping_guard' and not tgisinternal
  ) then raise exception 'FAIL: expense mapping database guard is missing.'; end if;

  if has_function_privilege('anon','public.guard_accounting_payment_mapping()','EXECUTE')
     or has_function_privilege('authenticated','public.guard_accounting_payment_mapping()','EXECUTE')
     or has_function_privilege('anon','public.guard_accounting_expense_mapping()','EXECUTE')
     or has_function_privilege('authenticated','public.guard_accounting_expense_mapping()','EXECUTE') then
    raise exception 'FAIL: mapping trigger functions must not be directly executable by app roles.';
  end if;
end;
$mapping_guard_contract$;

do $mapping_guard_runtime$
declare
  v_workspace uuid;
  v_asset uuid;
  v_expense uuid;
  v_liability uuid;
  v_payment_id uuid;
  v_expense_mapping_id uuid;
  v_denied boolean;
begin
  select id into v_workspace from public.workspaces order by created_at nulls last limit 1;
  if v_workspace is null then raise exception 'TEST BLOCKED: workspace fixture is required.'; end if;

  select id into v_asset from public.chart_of_accounts
  where workspace_id=v_workspace and account_type='asset' and is_active order by code limit 1;
  select id into v_expense from public.chart_of_accounts
  where workspace_id=v_workspace and account_type='expense' and is_active order by code limit 1;
  select id into v_liability from public.chart_of_accounts
  where workspace_id=v_workspace and account_type='liability' and is_active order by code limit 1;
  if v_asset is null or v_expense is null or v_liability is null then
    raise exception 'TEST BLOCKED: active asset, expense and liability account fixtures are required.';
  end if;

  insert into public.accounting_payment_mappings(workspace_id,payment_method,account_id)
  values(v_workspace,'cash',v_asset)
  on conflict(workspace_id,payment_method) do update set account_id=excluded.account_id
  returning id into v_payment_id;

  v_denied:=false;
  begin
    update public.accounting_payment_mappings set account_id=v_expense
    where id=v_payment_id and workspace_id=v_workspace;
  exception when others then
    if sqlerrm not like '%akun aset aktif%' then raise; end if;
    v_denied:=true;
  end;
  if not v_denied then raise exception 'FAIL: payment mapping accepted a non-asset account.'; end if;

  insert into public.accounting_expense_mappings(workspace_id,category_key,account_id)
  values(v_workspace,'[TEST] mapping guard',v_expense)
  on conflict(workspace_id,category_key) do update set account_id=excluded.account_id
  returning id into v_expense_mapping_id;

  v_denied:=false;
  begin
    update public.accounting_expense_mappings set account_id=v_asset
    where id=v_expense_mapping_id and workspace_id=v_workspace;
  exception when others then
    if sqlerrm not like '%akun beban aktif%' then raise; end if;
    v_denied:=true;
  end;
  if not v_denied then raise exception 'FAIL: expense mapping accepted a non-expense account.'; end if;

  update public.accounting_expense_mappings
  set category_key='  [TEST] MAPPING GUARD  '
  where id=v_expense_mapping_id and workspace_id=v_workspace;
  if not exists(select 1 from public.accounting_expense_mappings
    where id=v_expense_mapping_id and category_key='[test] mapping guard') then
    raise exception 'FAIL: expense category key was not canonicalized.';
  end if;

  raise notice 'PASS: payment mappings reject non-asset accounts; expense mappings reject non-expense accounts; expense keys are canonicalized.';
end;
$mapping_guard_runtime$;

rollback;
