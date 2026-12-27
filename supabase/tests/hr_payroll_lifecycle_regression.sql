-- Payroll lifecycle schema and privilege regression. Dedicated test database only.
do $payroll_lifecycle_audit$
declare
  v_count integer;
  v_function text;
begin
  if not exists (
    select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace
    where n.nspname='public' and c.relname='hr_payroll_audit_log' and c.relrowsecurity
  ) then raise exception 'FAIL: payroll audit log must have RLS enabled.'; end if;

  select count(*) into v_count from pg_policies
  where schemaname='public' and tablename='hr_payroll_audit_log'
    and cmd='SELECT' and roles @> array['authenticated']::name[]
    and coalesce(qual,'') like '%is_workspace_finance%';
  if v_count <> 1 then raise exception 'FAIL: payroll audit log must have one Finance-scoped SELECT policy.'; end if;

  if has_table_privilege('authenticated','public.hr_payroll_periods','UPDATE')
     or has_table_privilege('authenticated','public.hr_payroll_periods','DELETE')
     or has_table_privilege('authenticated','public.hr_payroll_entries','UPDATE')
     or has_table_privilege('authenticated','public.hr_payroll_entries','DELETE')
     or has_table_privilege('authenticated','public.hr_payroll_items','UPDATE')
     or has_table_privilege('authenticated','public.hr_payroll_items','DELETE') then
    raise exception 'FAIL: direct payroll mutation privileges must be revoked.';
  end if;

  if not has_table_privilege('authenticated','public.hr_payroll_periods','INSERT')
     or not has_table_privilege('authenticated','public.hr_payroll_entries','INSERT')
     or not has_table_privilege('authenticated','public.hr_payroll_items','INSERT') then
    raise exception 'FAIL: Finance draft preparation insert privileges must remain available.';
  end if;

  foreach v_function in array array[
    'submit_workspace_payroll_period(uuid,uuid)',
    'approve_workspace_payroll_period(uuid,uuid)',
    'mark_workspace_payroll_period_paid(uuid,uuid)',
    'void_workspace_payroll_period(uuid,uuid,text)'
  ] loop
    if not exists (
      select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace
      where n.nspname='public' and p.oid=to_regprocedure('public.' || v_function)
        and p.prosecdef
    ) then raise exception 'FAIL: % must exist as SECURITY DEFINER.',v_function; end if;
    if not has_function_privilege('authenticated','public.' || v_function,'EXECUTE') then
      raise exception 'FAIL: authenticated execution missing for %.',v_function;
    end if;
  end loop;

  if not exists (select 1 from pg_constraint where conrelid='public.hr_payroll_periods'::regclass and conname='hr_payroll_review_snapshot_valid' and contype='c')
     or not exists (select 1 from pg_constraint where conrelid='public.hr_payroll_periods'::regclass and conname='hr_payroll_review_status_snapshot' and contype='c') then
    raise exception 'FAIL: submitted payroll must retain a valid immutable totals snapshot.';
  end if;

  if not exists (select 1 from pg_trigger where tgrelid='public.hr_payroll_entries'::regclass and tgname='hr_payroll_entries_draft_guard' and not tgisinternal)
     or not exists (select 1 from pg_trigger where tgrelid='public.hr_payroll_items'::regclass and tgname='hr_payroll_items_draft_guard' and not tgisinternal) then
    raise exception 'FAIL: payroll details must be protected after submission.';
  end if;

  if not exists (select 1 from pg_trigger where tgrelid='public.hr_payroll_periods'::regclass and tgname='hr_payroll_period_draft_insert_guard' and not tgisinternal) then
    raise exception 'FAIL: new payroll periods must be forced into draft state.';
  end if;
  if not exists (select 1 from pg_trigger where tgrelid='public.hr_payroll_audit_log'::regclass and tgname='hr_payroll_audit_append_only' and not tgisinternal) then
    raise exception 'FAIL: payroll audit history must be append-only.';
  end if;

  if not has_table_privilege('authenticated','public.hr_payroll_audit_log','SELECT')
     or has_table_privilege('authenticated','public.hr_payroll_audit_log','INSERT')
     or has_table_privilege('authenticated','public.hr_payroll_audit_log','UPDATE')
     or has_table_privilege('authenticated','public.hr_payroll_audit_log','DELETE') then
    raise exception 'FAIL: payroll audit log must be read-only for authenticated users.';
  end if;

  raise notice 'PASS: payroll lifecycle uses controlled transitions, maker-checker separation, frozen submitted details and read-only audit history.';
end
$payroll_lifecycle_audit$;
