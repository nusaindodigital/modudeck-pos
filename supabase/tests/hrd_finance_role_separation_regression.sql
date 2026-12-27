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

  foreach v_table in array array[
    'hr_employee_compensation','hr_payroll_periods','hr_payroll_entries','hr_payroll_items'
  ] loop
    select c.relrowsecurity into v_rls
    from pg_class c join pg_namespace n on n.oid=c.relnamespace
    where n.nspname='public' and c.relname=v_table;
    if coalesce(v_rls,false) is not true then
      raise exception 'FAIL: % must have RLS enabled.',v_table;
    end if;
    select count(*) into v_policy_count
    from pg_policies where schemaname='public' and tablename=v_table;
    select coalesce(string_agg(coalesce(qual,'') || ' ' || coalesce(with_check,''),' '),'')
      into v_policy
    from pg_policies where schemaname='public' and tablename=v_table;
    if v_policy_count <> 4 or v_policy not like '%is_workspace_finance%' then
      raise exception 'FAIL: % must have four finance-gated CRUD policies; found %, policy text %.',
        v_table,v_policy_count,v_policy;
    end if;
  end loop;

  foreach v_table in array array['hr_employees','hr_attendance','hr_leave_requests','hr_overtime'] loop
    select count(*) into v_policy_count
    from pg_policies
    where schemaname='public' and tablename=v_table
      and coalesce(qual,'') like '%is_workspace_hrd%'
      and coalesce(with_check,'') like '%is_workspace_hrd%';
    if v_policy_count <> 4 and v_table <> 'hr_employees' then
      -- Employee master uses four command-specific policies, operational tables use one ALL policy.
      if v_policy_count <> 1 then
        raise exception 'FAIL: % must have HRD-gated RLS policies.',v_table;
      end if;
    elsif v_table = 'hr_employees' and v_policy_count <> 4 then
      raise exception 'FAIL: hr_employees must have four HRD-gated CRUD policies.';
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
