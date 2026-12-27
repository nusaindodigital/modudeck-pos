-- HR attendance, leave and overtime access-control contract audit. Dedicated test DB only.
do $hr_ops_policy_audit$
declare v_table text; v_rls boolean; v_policy_count integer;
begin
 foreach v_table in array array['hr_attendance','hr_leave_requests','hr_overtime'] loop
  select c.relrowsecurity into v_rls from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='public' and c.relname=v_table;
  if coalesce(v_rls,false) is not true then raise exception 'FAIL: % must have RLS enabled.',v_table; end if;
  select count(*) into v_policy_count from pg_policies where schemaname='public' and tablename=v_table and cmd='ALL' and (coalesce(qual,'') || coalesce(with_check,'')) like '%is_workspace_admin%';
  if v_policy_count < 1 then raise exception 'FAIL: % must have owner/admin-scoped ALL policy.',v_table; end if;
 end loop;
 if not exists (select 1 from pg_constraint where conrelid='public.hr_attendance'::regclass and conname='hr_attendance_one_per_day' and contype='u') then raise exception 'FAIL: attendance must prevent duplicate daily records.'; end if;
 if not exists (select 1 from pg_constraint where conrelid='public.hr_leave_requests'::regclass and conname='hr_leave_dates_valid' and contype='c') then raise exception 'FAIL: leave date range constraint is missing.'; end if;
 if not exists (select 1 from pg_constraint where conrelid='public.hr_overtime'::regclass and conname='hr_overtime_time_valid' and contype='c') then raise exception 'FAIL: overtime time range constraint is missing.'; end if;
 raise notice 'PASS: HR attendance, leave and overtime tables have RLS, owner/admin policies and core constraints.';
end
$hr_ops_policy_audit$;
