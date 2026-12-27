-- Payroll accounting mapping and posting security regression.
do $payroll_accounting_audit$
declare
  v_table text;
  v_policy_count integer;
  v_valid_policy_count integer;
  v_rls boolean;
begin
  foreach v_table in array array['accounting_payroll_settings','accounting_payroll_mappings'] loop
    select c.relrowsecurity into v_rls
    from pg_class c join pg_namespace n on n.oid=c.relnamespace
    where n.nspname='public' and c.relname=v_table;
    if coalesce(v_rls,false) is not true then
      raise exception 'FAIL: RLS must be enabled for %.',v_table;
    end if;
    select count(*) into v_policy_count from pg_policies
    where schemaname='public' and tablename=v_table;
    select count(*) into v_valid_policy_count from pg_policies
    where schemaname='public' and tablename=v_table
      and cmd='ALL' and roles @> array['authenticated']::name[]
      and coalesce(qual,'') like '%is_workspace_admin%'
      and coalesce(with_check,'') like '%is_workspace_admin%';
    if v_policy_count<>1 or v_valid_policy_count<>1 then
      raise exception 'FAIL: % must have exactly one Owner/Admin ALL policy.',v_table;
    end if;
    if not has_table_privilege('authenticated',format('public.%I',v_table),'SELECT')
       or not has_table_privilege('authenticated',format('public.%I',v_table),'INSERT')
       or not has_table_privilege('authenticated',format('public.%I',v_table),'UPDATE')
       or not has_table_privilege('authenticated',format('public.%I',v_table),'DELETE') then
      raise exception 'FAIL: authenticated SQL grants are incomplete for %.',v_table;
    end if;
  end loop;

  if exists (
    select 1 from public.workspaces w
    left join public.accounting_payroll_settings s on s.workspace_id=w.id
    where s.workspace_id is null
  ) then raise exception 'FAIL: a workspace is missing its payroll payable account setting.'; end if;

  if exists (
    select 1 from public.accounting_payroll_settings s
    join public.chart_of_accounts a on a.id=s.payroll_payable_account_id and a.workspace_id=s.workspace_id
    where a.account_type<>'liability' or not a.is_active
  ) then raise exception 'FAIL: payroll payable settings must point to active liability accounts.'; end if;

  if exists (
    select 1 from public.workspaces w
    left join public.accounting_payroll_mappings m
      on m.workspace_id=w.id and m.item_type='earning' and m.item_code='BASE'
    left join public.chart_of_accounts a on a.id=m.account_id and a.workspace_id=m.workspace_id
    where m.id is null or a.account_type<>'expense' or not a.is_active
  ) then raise exception 'FAIL: base salary must have an active expense account mapping.'; end if;

  if not exists (
    select 1 from pg_trigger
    where tgrelid='public.accounting_payroll_mappings'::regclass
      and tgname='accounting_payroll_mapping_guard' and not tgisinternal
  ) then raise exception 'FAIL: payroll component account type guard is missing.'; end if;

  if not exists (
    select 1 from pg_constraint
    where conrelid='public.hr_payroll_periods'::regclass
      and conname='hr_payroll_period_journal_workspace_fk' and contype='f'
  ) then raise exception 'FAIL: payroll period journal relation must be tenant-scoped.'; end if;

  if not has_function_privilege('authenticated','public.mark_workspace_payroll_period_paid(uuid,uuid)','EXECUTE') then
    raise exception 'FAIL: authenticated Owner/Admin must execute the guarded paid transition.';
  end if;
  if has_function_privilege('authenticated','public.post_workspace_payroll_journal(uuid,uuid)','EXECUTE')
     or has_function_privilege('anon','public.post_workspace_payroll_journal(uuid,uuid)','EXECUTE') then
    raise exception 'FAIL: direct journal posting must be private to the paid transition.';
  end if;

  raise notice 'PASS: payroll mappings are Owner/Admin-only, type-safe, tenant-scoped, seeded with base salary/payable defaults, and journal posting is only reachable through the guarded payment transition.';
end
$payroll_accounting_audit$;
