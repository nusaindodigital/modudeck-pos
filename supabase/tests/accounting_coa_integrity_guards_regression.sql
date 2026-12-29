-- MODUDECK POS 037: chart-of-accounts integrity regression.
-- Disposable local Supabase CI only; all writes are rolled back.
begin;
do $coa_guard_contract$
begin
  if not exists (select 1 from pg_trigger where tgrelid='public.chart_of_accounts'::regclass
    and tgname='chart_of_accounts_integrity_guard' and not tgisinternal) then
    raise exception 'FAIL: chart of accounts integrity trigger is missing.';
  end if;
  if has_function_privilege('anon','public.guard_chart_of_accounts_integrity()','EXECUTE')
    or has_function_privilege('authenticated','public.guard_chart_of_accounts_integrity()','EXECUTE') then
    raise exception 'FAIL: chart of accounts trigger function must not be directly executable by app roles.';
  end if;
end;
$coa_guard_contract$;
do $coa_guard_runtime$
declare v_workspace uuid; v_account uuid; v_denied boolean;
begin
  select m.workspace_id,m.account_id into v_workspace,v_account
  from public.accounting_payment_mappings m
  join public.chart_of_accounts a on a.id=m.account_id and a.workspace_id=m.workspace_id
  where a.account_type='asset' and a.is_active order by m.workspace_id,m.payment_method limit 1;
  if v_workspace is null or v_account is null then
    raise exception 'TEST BLOCKED: an active payment mapping fixture is required.';
  end if;
  v_denied:=false;
  begin
    update public.chart_of_accounts set is_active=false where id=v_account and workspace_id=v_workspace;
  exception when others then
    if sqlerrm not like '%masih digunakan dalam pemetaan akuntansi%' then raise; end if;
    v_denied:=true;
  end;
  if not v_denied then raise exception 'FAIL: an account used by a payment mapping was deactivated.'; end if;
  v_denied:=false;
  begin
    update public.chart_of_accounts set account_type='liability' where id=v_account and workspace_id=v_workspace;
  exception when others then
    if sqlerrm not like '%Jenis akun tidak dapat diubah selama masih digunakan%' then raise; end if;
    v_denied:=true;
  end;
  if not v_denied then raise exception 'FAIL: account type changed while referenced by a payment mapping.'; end if;
  raise notice 'PASS: mapped accounts cannot be deactivated or reclassified while mapping references remain.';
end;
$coa_guard_runtime$;
rollback;
