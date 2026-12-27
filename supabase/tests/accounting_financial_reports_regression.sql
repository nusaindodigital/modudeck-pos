-- MODUDECK POS 031: accounting report RPC security and calculation contract audit.
-- Read-only checks; functional data-path coverage is performed by the CI fixture suite.
do $report_audit$
declare
  v_balances regprocedure;
  v_ledger regprocedure;
  v_def text;
  v_posted_filter_count integer;
begin
  v_balances := to_regprocedure('public.get_workspace_accounting_balances(uuid,date,date)');
  v_ledger := to_regprocedure('public.get_workspace_general_ledger(uuid,uuid,date,date)');
  if v_balances is null or v_ledger is null then
    raise exception 'FAIL: accounting report RPCs are missing.';
  end if;

  select lower(pg_get_functiondef(v_balances)) into v_def;
  if position('is_workspace_admin' in v_def)=0
     or position('je.status=''posted''' in v_def)=0
     or position('p_date_from' in v_def)=0
     or position('p_date_to' in v_def)=0 then
    raise exception 'FAIL: balance report must enforce Owner/Admin, posted-only journals, and date range.';
  end if;

  v_posted_filter_count := (
    length(v_def)-length(replace(v_def,'filter (where je.id is not null',''))
  ) / length('filter (where je.id is not null');
  if v_posted_filter_count <> 6 then
    raise exception 'FAIL: all six opening/period/closing debit-credit aggregates must exclude unmatched non-posted journal rows; found % filters.',v_posted_filter_count;
  end if;

  select lower(pg_get_functiondef(v_ledger)) into v_def;
  if position('is_workspace_admin' in v_def)=0
     or position('je.status=''posted''' in v_def)=0
     or position('jl.workspace_id=p_workspace_id' in v_def)=0
     or position('jl.account_id=p_account_id' in v_def)=0
     or position('running_balance' in v_def)=0 then
    raise exception 'FAIL: general ledger must enforce tenant/account scope, posted-only journals and running balance.';
  end if;

  if has_function_privilege('anon',v_balances,'EXECUTE')
     or has_function_privilege('anon',v_ledger,'EXECUTE')
     or not has_function_privilege('authenticated',v_balances,'EXECUTE')
     or not has_function_privilege('authenticated',v_ledger,'EXECUTE') then
    raise exception 'FAIL: accounting report RPC grants are incorrect.';
  end if;

  raise notice 'PASS: accounting report RPCs enforce Owner/Admin and tenant/date/account scope; all six balance aggregates exclude draft/reversed source rows; ledger is posted-only; execution is authenticated-only.';
end
$report_audit$;
