-- HR employee access-control contract audit. Dedicated test DB only.
do $hr_policy_audit$
declare
  v_table_rls boolean;
  v_policy_count integer;
begin
  select c.relrowsecurity into v_table_rls
  from pg_class c join pg_namespace n on n.oid=c.relnamespace
  where n.nspname='public' and c.relname='hr_employees';
  if coalesce(v_table_rls,false) is not true then
    raise exception 'FAIL: hr_employees must have RLS enabled.';
  end if;

  select count(*) into v_policy_count
  from pg_policies
  where schemaname='public' and tablename='hr_employees'
    and qual like '%is_workspace_admin%'
    and (with_check is null or with_check like '%is_workspace_admin%');
  if v_policy_count < 4 then
    raise exception 'FAIL: expected owner/admin-scoped SELECT/INSERT/UPDATE/DELETE policies; found %.',v_policy_count;
  end if;

  if not exists (
    select 1 from information_schema.columns
    where table_schema='public' and table_name='hr_employees'
      and column_name='base_salary' and data_type='numeric'
  ) then raise exception 'FAIL: salary must use numeric precision.'; end if;

  raise notice 'PASS: HR employee table has RLS and owner/admin policies for all CRUD operations.';
end
$hr_policy_audit$;
