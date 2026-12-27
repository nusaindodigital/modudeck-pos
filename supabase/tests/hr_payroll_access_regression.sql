-- Payroll foundation access and integrity contract audit. Dedicated test DB only.
do $hr_payroll_policy_audit$
declare
  v_table text;
  v_rls boolean;
  v_policy_count integer;
  v_admin_policy_count integer;
begin
  foreach v_table in array array['hr_payroll_periods','hr_payroll_entries','hr_payroll_items'] loop
    select c.relrowsecurity into v_rls
    from pg_class c join pg_namespace n on n.oid=c.relnamespace
    where n.nspname='public' and c.relname=v_table;
    if coalesce(v_rls,false) is not true then
      raise exception 'FAIL: % must have RLS enabled.',v_table;
    end if;

    select count(*) into v_policy_count
    from pg_policies
    where schemaname='public' and tablename=v_table;

    select count(*) into v_admin_policy_count
    from pg_policies
    where schemaname='public' and tablename=v_table
      and cmd='ALL'
      and roles @> array['authenticated']::name[]
      and coalesce(qual,'') like '%is_workspace_finance%'
      and coalesce(with_check,'') like '%is_workspace_finance%';

    -- PostgreSQL permissive policies are OR-combined. Any additional policy
    -- could unintentionally widen payroll access, so require exactly one policy.
    if v_policy_count <> 1 or v_admin_policy_count <> 1 then
      raise exception 'FAIL: % must have exactly one authenticated Owner/Admin/Finance ALL policy; found total %, valid %.',
        v_table,v_policy_count,v_admin_policy_count;
    end if;

    if not has_table_privilege('authenticated',format('public.%I',v_table),'SELECT') then
      raise exception 'FAIL: authenticated SELECT grant is missing for %.',v_table;
    end if;
    if v_table <> 'hr_payroll_items'
       and not has_table_privilege('authenticated',format('public.%I',v_table),'INSERT') then
      raise exception 'FAIL: authenticated draft INSERT grant is missing for %.',v_table;
    end if;
    if v_table = 'hr_payroll_items' and (
       has_table_privilege('authenticated',format('public.%I',v_table),'INSERT')
       or has_table_privilege('authenticated',format('public.%I',v_table),'UPDATE')
       or has_table_privilege('authenticated',format('public.%I',v_table),'DELETE')
    ) then
      raise exception 'FAIL: direct payroll component writes must be revoked; use the reconciled RPC.';
    end if;
    if v_table <> 'hr_payroll_items' and (
       has_table_privilege('authenticated',format('public.%I',v_table),'UPDATE')
       or has_table_privilege('authenticated',format('public.%I',v_table),'DELETE')
    ) then
      raise exception 'FAIL: authenticated direct update/delete must be revoked for %; use guarded lifecycle RPCs.',v_table;
    end if;
  end loop;

  if not exists (select 1 from pg_constraint where conrelid='public.hr_payroll_entries'::regclass and conname='hr_payroll_net_matches_components' and contype='c') then
    raise exception 'FAIL: payroll net amount must reconcile to gross less deductions.';
  end if;
  if not exists (select 1 from pg_constraint where conrelid='public.hr_payroll_entries'::regclass and conname='hr_payroll_entry_employee_workspace_fk' and contype='f') then
    raise exception 'FAIL: payroll employee relation must be tenant-scoped.';
  end if;
  if not exists (select 1 from pg_constraint where conrelid='public.hr_payroll_entries'::regclass and conname='hr_payroll_entry_period_workspace_fk' and contype='f') then
    raise exception 'FAIL: payroll period relation must be tenant-scoped.';
  end if;
  if not exists (select 1 from pg_constraint where conrelid='public.hr_payroll_items'::regclass and conname='hr_payroll_item_entry_workspace_fk' and contype='f') then
    raise exception 'FAIL: payroll items must be tenant-scoped to their payroll entry.';
  end if;
  if not exists (select 1 from pg_constraint where conrelid='public.hr_payroll_periods'::regclass and conname='hr_payroll_status_metadata' and contype='c') then
    raise exception 'FAIL: approved and paid periods must retain approval/payment metadata.';
  end if;
  if not exists (select 1 from pg_constraint where conrelid='public.hr_payroll_entries'::regclass and conname='hr_payroll_employee_snapshot_nonempty' and contype='c') then
    raise exception 'FAIL: employee payroll snapshots must not be empty.';
  end if;
  if not exists (select 1 from pg_constraint where conrelid='public.hr_payroll_entries'::regclass and conname='hr_payroll_entry_period_employee_unique' and contype='u') then
    raise exception 'FAIL: one employee must have at most one payroll entry per period.';
  end if;
  if not exists (select 1 from pg_constraint where conrelid='public.hr_payroll_periods'::regclass and conname='hr_payroll_period_workspace_id_unique' and contype='u') then
    raise exception 'FAIL: payroll periods must expose the tenant-scoped composite key required by child foreign keys.';
  end if;
  if not exists (select 1 from pg_constraint where conrelid='public.hr_payroll_entries'::regclass and conname='hr_payroll_entry_workspace_id_unique' and contype='u') then
    raise exception 'FAIL: payroll entries must expose the tenant-scoped composite key required by payroll item foreign keys.';
  end if;
  if not exists (select 1 from pg_constraint where conrelid='public.hr_payroll_periods'::regclass and conname='hr_payroll_period_dates_valid' and contype='c') then
    raise exception 'FAIL: payroll period dates must be valid.';
  end if;

  raise notice 'PASS: payroll tables have exclusive Finance/Owner/Admin RLS policies, guarded draft inserts and component RPC writes, tenant-scoped relations and integrity constraints.';
end
$hr_payroll_policy_audit$;
