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

  select count(*) into v_posted_filter_count
  from regexp_matches(v_def, 'je[.]id[[:space:]]+is[[:space:]]+not[[:space:]]+null', 'g');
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

-- Runtime calculation regression: posted-only opening, period and closing totals.
-- All fixture journals use historical dates and are rolled back at the end.
begin;

do $financial_report_runtime$
declare
  v_workspace uuid;
  v_owner uuid;
  v_bank uuid;
  v_equity uuid;
  v_report record;
  v_ledger_count bigint;
  v_last_running_balance numeric(16,2);
  v_prefix text := 'TEST-FIN-RPT-' || upper(substr(replace(gen_random_uuid()::text,'-',''),1,12));
begin
  select workspace_id,user_id into v_workspace,v_owner
  from public.memberships
  where role='owner'
  order by created_at nulls last
  limit 1;

  if v_workspace is null or v_owner is null then
    raise exception 'TEST BLOCKED: owner workspace fixture is required.';
  end if;

  select id into v_bank
  from public.chart_of_accounts
  where workspace_id=v_workspace and code='1002'
    and account_type='asset' and normal_balance='debit' and is_active;

  select id into v_equity
  from public.chart_of_accounts
  where workspace_id=v_workspace and code='3001'
    and account_type='equity' and is_active;

  if v_bank is null or v_equity is null then
    raise exception 'TEST BLOCKED: active Bank 1002 and Equity 3001 accounts are required.';
  end if;

  perform set_config('request.jwt.claim.sub',v_owner::text,true);
  perform set_config('request.jwt.claims',
    jsonb_build_object('sub',v_owner::text,'role','authenticated')::text,true);

  -- Opening balance: posted before the report period (+100 debit).
  insert into public.journal_entries
    (workspace_id,entry_no,entry_date,description,source_type,source_id,status,created_by,posted_at)
  values
    (v_workspace,v_prefix||'-OPEN',date '1899-12-31','[TEST] report opening',
      'test_financial_report',gen_random_uuid(),'posted',v_owner,now());
  insert into public.journal_lines(workspace_id,journal_entry_id,account_id,description,debit,credit)
  select v_workspace,je.id,a.account_id,a.description,a.debit,a.credit
  from public.journal_entries je
  cross join (values
    (v_bank,'[TEST] opening bank',100::numeric,0::numeric),
    (v_equity,'[TEST] opening equity',0::numeric,100::numeric)
  ) as a(account_id,description,debit,credit)
  where je.workspace_id=v_workspace and je.entry_no=v_prefix||'-OPEN';

  -- Posted period movement: +200 debit and -50 credit.
  insert into public.journal_entries
    (workspace_id,entry_no,entry_date,description,source_type,source_id,status,created_by,posted_at)
  values
    (v_workspace,v_prefix||'-PERIOD-1',date '1900-01-10','[TEST] report period debit',
      'test_financial_report',gen_random_uuid(),'posted',v_owner,now()),
    (v_workspace,v_prefix||'-PERIOD-2',date '1900-01-20','[TEST] report period credit',
      'test_financial_report',gen_random_uuid(),'posted',v_owner,now());

  insert into public.journal_lines(workspace_id,journal_entry_id,account_id,description,debit,credit)
  select v_workspace,je.id,v_bank,'[TEST] period bank movement',200,0
  from public.journal_entries je
  where je.workspace_id=v_workspace and je.entry_no=v_prefix||'-PERIOD-1';
  insert into public.journal_lines(workspace_id,journal_entry_id,account_id,description,debit,credit)
  select v_workspace,je.id,v_equity,'[TEST] period counterpart',0,200
  from public.journal_entries je
  where je.workspace_id=v_workspace and je.entry_no=v_prefix||'-PERIOD-1';

  insert into public.journal_lines(workspace_id,journal_entry_id,account_id,description,debit,credit)
  select v_workspace,je.id,v_equity,'[TEST] period counterpart',50,0
  from public.journal_entries je
  where je.workspace_id=v_workspace and je.entry_no=v_prefix||'-PERIOD-2';
  insert into public.journal_lines(workspace_id,journal_entry_id,account_id,description,debit,credit)
  select v_workspace,je.id,v_bank,'[TEST] period bank credit',0,50
  from public.journal_entries je
  where je.workspace_id=v_workspace and je.entry_no=v_prefix||'-PERIOD-2';

  -- Rows that must never enter the report: after period, draft, reversed.
  insert into public.journal_entries
    (workspace_id,entry_no,entry_date,description,source_type,source_id,status,created_by,posted_at)
  values
    (v_workspace,v_prefix||'-AFTER',date '1900-02-01','[TEST] after report end',
      'test_financial_report',gen_random_uuid(),'posted',v_owner,now()),
    (v_workspace,v_prefix||'-DRAFT',date '1900-01-15','[TEST] draft excluded',
      'test_financial_report',gen_random_uuid(),'draft',v_owner,null),
    (v_workspace,v_prefix||'-REVERSED',date '1900-01-16','[TEST] reversed excluded',
      'test_financial_report',gen_random_uuid(),'reversed',v_owner,now());

  insert into public.journal_lines(workspace_id,journal_entry_id,account_id,description,debit,credit)
  select v_workspace,je.id,v_bank,'[TEST] excluded bank debit',x.amount,0
  from public.journal_entries je
  join (values
    (v_prefix||'-AFTER',400::numeric),
    (v_prefix||'-DRAFT',700::numeric),
    (v_prefix||'-REVERSED',900::numeric)
  ) x(entry_no,amount) on x.entry_no=je.entry_no
  where je.workspace_id=v_workspace;
  insert into public.journal_lines(workspace_id,journal_entry_id,account_id,description,debit,credit)
  select v_workspace,je.id,v_equity,'[TEST] excluded counterpart',0,x.amount
  from public.journal_entries je
  join (values
    (v_prefix||'-AFTER',400::numeric),
    (v_prefix||'-DRAFT',700::numeric),
    (v_prefix||'-REVERSED',900::numeric)
  ) x(entry_no,amount) on x.entry_no=je.entry_no
  where je.workspace_id=v_workspace;

  select * into v_report
  from public.get_workspace_accounting_balances(v_workspace,date '1900-01-01',date '1900-01-31')
  where account_id=v_bank;

  if not found then
    raise exception 'FAIL: bank account is missing from financial balance report.';
  end if;

  if v_report.opening_debit<>100 or v_report.opening_credit<>0
     or v_report.period_debit<>200 or v_report.period_credit<>50
     or v_report.closing_debit<>300 or v_report.closing_credit<>50 then
    raise exception 'FAIL: unexpected posted-only balances. Opening D/C %/%, period D/C %/%, closing D/C %/%.',
      v_report.opening_debit,v_report.opening_credit,
      v_report.period_debit,v_report.period_credit,
      v_report.closing_debit,v_report.closing_credit;
  end if;

  select count(*), (array_agg(running_balance order by entry_date desc))[1]
    into v_ledger_count,v_last_running_balance
  from public.get_workspace_general_ledger(v_workspace,v_bank,date '1900-01-01',date '1900-01-31');

  if v_ledger_count<>2 or v_last_running_balance<>250 then
    raise exception 'FAIL: general ledger must contain two posted period lines and finish at 250; found % lines and ending balance %.',
      v_ledger_count,v_last_running_balance;
  end if;

  raise notice 'PASS: financial report runtime totals exclude future, draft and reversed journals; opening=100, period debit/credit=200/50, closing debit/credit=300/50; ledger ending balance=250.';
end
$financial_report_runtime$;

rollback;
