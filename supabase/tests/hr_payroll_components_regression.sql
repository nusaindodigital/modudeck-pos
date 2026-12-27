-- MODUDECK POS payroll component security regression.
do $payroll_components$
declare
  fn record;
  item_rls boolean;
  policy_count integer;
begin
  if to_regclass('public.hr_payroll_items') is null then
    raise exception 'FAIL: hr_payroll_items table is missing.';
  end if;
  select c.relrowsecurity into item_rls
  from pg_class c where c.oid='public.hr_payroll_items'::regclass;
  if not item_rls then raise exception 'FAIL: payroll items RLS is disabled.'; end if;

  select count(*) into policy_count
  from pg_policies
  where schemaname='public' and tablename='hr_payroll_items'
    and policyname='Finance roles can manage payroll items';
  if policy_count <> 1 then
    raise exception 'FAIL: expected the Finance/Owner/Admin payroll items policy.';
  end if;

  if not has_table_privilege('authenticated','public.hr_payroll_items','SELECT') then
    raise exception 'FAIL: authenticated payroll readers lack SELECT.';
  end if;
  if has_table_privilege('authenticated','public.hr_payroll_items','INSERT')
     or has_table_privilege('authenticated','public.hr_payroll_items','UPDATE')
     or has_table_privilege('authenticated','public.hr_payroll_items','DELETE') then
    raise exception 'FAIL: direct writes to payroll items must be revoked.';
  end if;

  select p.prosecdef,p.proconfig,p.proacl
  into fn
  from pg_proc p
  where p.oid='public.set_workspace_payroll_entry_items(uuid,uuid,jsonb)'::regprocedure;
  if not found then
    raise exception 'FAIL: payroll component RPC is missing.';
  end if;
  if not fn.prosecdef then
    raise exception 'FAIL: payroll component RPC must be SECURITY DEFINER.';
  end if;
  if not exists(select 1 from unnest(coalesce(fn.proconfig,array[]::text[])) as config(setting) where setting like 'search_path=%') then
    raise exception 'FAIL: payroll component RPC must pin search_path.';
  end if;
  if not has_function_privilege('authenticated','public.set_workspace_payroll_entry_items(uuid,uuid,jsonb)','EXECUTE') then
    raise exception 'FAIL: authenticated Finance RPC execution grant is missing.';
  end if;
  if has_function_privilege('anon','public.set_workspace_payroll_entry_items(uuid,uuid,jsonb)','EXECUTE') then
    raise exception 'FAIL: anonymous users must not execute payroll component RPC.';
  end if;

  if not exists (
    select 1 from pg_trigger
    where tgrelid='public.hr_payroll_periods'::regclass
      and tgname='hr_payroll_submission_components_guard' and not tgisinternal
  ) then
    raise exception 'FAIL: payroll submission must enforce component reconciliation at database level.';
  end if;

  raise notice 'PASS: payroll component writes are available only through the tenant-checked Finance RPC, with read-only RLS access.';
end
$payroll_components$;
