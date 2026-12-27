-- Payroll foundation access and integrity contract audit. Dedicated test DB only.
do $hr_payroll_policy_audit$
declare
  v_table text;
  v_rls boolean;
  v_policy_count integer;
begin
  foreach v_table in array array['hr_payroll_periods','hr_payroll_entries','hr_payroll_items'] loop
    select c.relrowsecurity into v_rls
    from pg_class c join pg_namespace n on n.oid=c.relnamespace
    where n.nspname='public' and c.relname=v_table;
    if coalesce(v_rls,false) is not true then
      raise exception 'FAIL: % must have RLS enabled.',v_table;
    end if;
    select count(*) into v_policy_count from pg_policies
    where schemaname='public' and tablename=v_table and cmd='ALL'
      and (coalesce(qual,'') || coalesce(with_check,'')) like '%is_workspace_admin%';
    if v_policy_count < 1 then
      raise exception 'FAIL: % must have owner/admin-scoped ALL policy.',v_table;
    end if;
  end loop;

  if not exists (select 1 from pg_constraint where conrelid='public.hr_payroll_entries'::regclass and conname='hr_payroll_net_matches_components' and contype='c') then
    raise exception 'FAIL: payroll net amount must reconcile to gross less deductions.';
  end if;
  if not exists (select 1 from pg_constraint where conrelid='public.hr_payroll_entries'::regclass and conname='hr_payroll_entry_employee_workspace_fk' and contype='f') then
    raise exception 'FAIL: payroll employee relation must be tenant-scoped.';
  end if;
  if not exists (select 1 from pg_constraint where conrelid='public.hr_payroll_items'::regclass and conname='hr_payroll_item_entry_workspace_fk' and contype='f') then
    raise exception 'FAIL: payroll items must be tenant-scoped to their payroll entry.';
  end if;
  if not exists (select 1 from pg_constraint where conrelid='public.hr_payroll_periods'::regclass and conname='hr_payroll_status_metadata' and contype='c') then
    raise exception 'FAIL: approved and paid periods must retain approval/payment metadata.';
  end if;
  raise notice 'PASS: payroll tables have owner/admin RLS, tenant-scoped relations and reconciliation constraints.';
end
$hr_payroll_policy_audit$;
