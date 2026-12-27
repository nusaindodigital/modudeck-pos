-- HRD / Finance separation contract audit. Dedicated test DB only.
do $hrd_finance_role_audit$
declare
  v_table text;
  v_policy_count integer;
  v_rls boolean;
  v_policy text;
begin
  if not exists (
    select 1 from pg_constraint
    where conrelid='public.memberships'::regclass
      and conname='memberships_role_check'
      and pg_get_constraintdef(oid) like '%hrd%'
      and pg_get_constraintdef(oid) like '%finance%'
  ) then
    raise exception 'FAIL: memberships must allow HRD and Finance roles.';
  end if;

  if exists (
    select 1 from information_schema.columns
    where table_schema='public' and table_name='hr_employees' and column_name='base_salary'
  ) then
    raise exception 'FAIL: salary must not remain on hr_employees where HRD can read it.';
  end if;

  -- Compensation is readable by Finance but writable only through its guarded RPC.
  select count(*) into v_policy_count
  from pg_policies
  where schemaname='public' and tablename='hr_employee_compensation'
    and cmd='SELECT' and coalesce(qual,'') like '%is_workspace_finance%';
  if v_policy_count <> 1
     or has_table_privilege('authenticated','public.hr_employee_compensation','INSERT')
     or has_table_privilege('authenticated','public.hr_employee_compensation','UPDATE')
     or has_table_privilege('authenticated','public.hr_employee_compensation','DELETE') then
    raise exception 'FAIL: compensation must be Finance-readable and writable only through the guarded RPC.';
  end if;

  -- Payroll tables use one permissive ALL policy each; permissive policies are OR-combined.
  foreach v_table in array array['hr_payroll_periods','hr_payroll_entries','hr_payroll_items'] loop
    select c.relrowsecurity into v_rls
    from pg_class c join pg_namespace n on n.oid=c.relnamespace
    where n.nspname='public' and c.relname=v_table;
    if coalesce(v_rls,false) is not true then
      raise exception 'FAIL: % must have RLS enabled.',v_table;
    end if;
    select count(*) into v_policy_count
    from pg_policies
    where schemaname='public' and tablename=v_table
      and cmd='ALL'
      and coalesce(qual,'') like '%is_workspace_finance%'
      and coalesce(with_check,'') like '%is_workspace_finance%';
    if v_policy_count <> 1 then
      raise exception 'FAIL: % must have exactly one Finance-gated ALL policy.',v_table;
    end if;
  end loop;

  -- Employee master has separate command policies; operational HR tables use one ALL policy.
  select count(*) into v_policy_count
  from pg_policies
  where schemaname='public' and tablename='hr_employees'
    and (coalesce(qual,'') like '%is_workspace_hrd%' or coalesce(with_check,'') like '%is_workspace_hrd%');
  if v_policy_count <> 4 then
    raise exception 'FAIL: employee master must have four HRD-gated CRUD policies.';
  end if;

  foreach v_table in array array['hr_attendance','hr_leave_requests','hr_overtime'] loop
    select count(*) into v_policy_count
    from pg_policies
    where schemaname='public' and tablename=v_table
      and cmd='ALL'
      and coalesce(qual,'') like '%is_workspace_hrd%'
      and coalesce(with_check,'') like '%is_workspace_hrd%';
    if v_policy_count <> 1 then
      raise exception 'FAIL: % must have exactly one HRD-gated ALL policy.',v_table;
    end if;
  end loop;

  if not exists (
    select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace
    where n.nspname='public' and p.proname='get_workspace_payroll_employees'
      and p.prosecdef is true
      and p.prosrc like '%is_workspace_finance%'
  ) then
    raise exception 'FAIL: payroll directory RPC must be SECURITY DEFINER and Finance-gated.';
  end if;

  if not exists (
    select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace
    where n.nspname='public' and p.proname='set_workspace_employee_compensation'
      and p.prosecdef is true
      and p.prosrc like '%is_workspace_finance%'
  ) then
    raise exception 'FAIL: compensation RPC must be SECURITY DEFINER and Finance-gated.';
  end if;

  if not has_function_privilege('authenticated','public.get_workspace_payroll_employees(uuid)','EXECUTE')
     or not has_function_privilege('authenticated','public.set_workspace_employee_compensation(uuid,uuid,numeric,date,text)','EXECUTE') then
    raise exception 'FAIL: authenticated role must have the required guarded RPC grants.';
  end if;

  raise notice 'PASS: HRD employee/operations policies, Finance compensation/payroll policies, salary isolation and guarded payroll RPC contracts verified.';
end
$hrd_finance_role_audit$;
