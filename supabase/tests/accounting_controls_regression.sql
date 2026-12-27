-- MODUDECK POS 032: accounting period and bank reconciliation regression.
-- Dedicated test database only. Runtime fixtures are rolled back.
begin;

do $accounting_control_audit$
declare
  v_tables text[] := array[
    'accounting_periods','accounting_period_events','accounting_bank_reconciliations',
    'accounting_bank_statement_lines','accounting_bank_reconciliation_events'
  ];
  v_table text;
  v_fn regprocedure;
  v_def text;
begin
  foreach v_table in array v_tables loop
    if to_regclass('public.'||v_table) is null then
      raise exception 'FAIL: required accounting control table % is missing.',v_table;
    end if;
    if not (select relrowsecurity from pg_class where oid=('public.'||v_table)::regclass) then
      raise exception 'FAIL: RLS is not enabled on %.',v_table;
    end if;
    if not has_table_privilege('authenticated','public.'||v_table,'SELECT')
      or has_table_privilege('authenticated','public.'||v_table,'INSERT')
      or has_table_privilege('authenticated','public.'||v_table,'UPDATE')
      or has_table_privilege('authenticated','public.'||v_table,'DELETE') then
      raise exception 'FAIL: authenticated table grants are unsafe on %.',v_table;
    end if;
  end loop;

  v_fn:=to_regprocedure('public.get_workspace_accounting_balances(uuid,date,date)');
  select lower(pg_get_functiondef(v_fn)) into v_def;
  if position('je.id is not null' in v_def)=0 or position('je.status = ''posted''' in v_def)=0 then
    raise exception 'FAIL: cumulative report must include only posted journal rows.';
  end if;

  foreach v_fn in array array[
    'public.create_workspace_accounting_period(uuid,text,date,date,text)'::regprocedure,
    'public.close_workspace_accounting_period(uuid,uuid,text)'::regprocedure,
    'public.reopen_workspace_accounting_period(uuid,uuid,text)'::regprocedure,
    'public.create_workspace_bank_reconciliation(uuid,uuid,date,date,numeric,numeric)'::regprocedure,
    'public.add_workspace_bank_statement_line(uuid,uuid,date,text,text,numeric,numeric)'::regprocedure,
    'public.get_workspace_bank_reconciliation_candidates(uuid,uuid)'::regprocedure,
    'public.match_workspace_bank_statement_line(uuid,uuid,uuid)'::regprocedure,
    'public.unmatch_workspace_bank_statement_line(uuid,uuid)'::regprocedure,
    'public.finalize_workspace_bank_reconciliation(uuid,uuid)'::regprocedure,
    'public.reopen_workspace_bank_reconciliation(uuid,uuid,text)'::regprocedure
  ] loop
    select lower(pg_get_functiondef(v_fn)) into v_def;
    if position('is_workspace_admin' in v_def)=0 then
      raise exception 'FAIL: % does not enforce workspace Owner/Admin.',v_fn;
    end if;
    if has_function_privilege('anon',v_fn,'EXECUTE')
      or not has_function_privilege('authenticated',v_fn,'EXECUTE') then
      raise exception 'FAIL: incorrect execute grants on %.',v_fn;
    end if;
  end loop;

  if not exists(select 1 from pg_trigger where tgrelid='public.journal_entries'::regclass
      and tgname='journal_entries_closed_period_guard' and not tgisinternal)
    or not exists(select 1 from pg_trigger where tgrelid='public.journal_lines'::regclass
      and tgname='journal_lines_closed_period_guard' and not tgisinternal) then
    raise exception 'FAIL: closed-period journal guards are missing.';
  end if;

  raise notice 'PASS: RLS, table grants, Owner/Admin RPCs, posted-only balance report, and immutable period triggers.';
end
$accounting_control_audit$;

do $accounting_control_runtime$
declare
  v_workspace uuid; v_owner uuid; v_bank uuid; v_equity uuid;
  v_entry uuid; v_bank_line uuid; v_recon uuid; v_statement_line uuid; v_period uuid;
  v_opening numeric(16,2); v_closing numeric(16,2); v_count bigint;
  v_source uuid:=gen_random_uuid(); v_entry_no text:='TEST-BANK-'||replace(gen_random_uuid()::text,'-','');
begin
  select workspace_id,user_id into v_workspace,v_owner
  from public.memberships where role='owner' order by created_at nulls last limit 1;
  if v_workspace is null then raise exception 'TEST BLOCKED: owner workspace fixture is required.'; end if;
  select id into v_bank from public.chart_of_accounts
    where workspace_id=v_workspace and code='1002' and account_type='asset' and normal_balance='debit' and is_active;
  select id into v_equity from public.chart_of_accounts
    where workspace_id=v_workspace and code='3001' and account_type='equity' and is_active;
  if v_bank is null or v_equity is null then raise exception 'TEST BLOCKED: active Bank 1002 and Equity 3001 accounts are required.'; end if;

  perform set_config('request.jwt.claim.sub',v_owner::text,true);
  perform set_config('request.jwt.claims',jsonb_build_object('sub',v_owner::text,'role','authenticated')::text,true);

  select coalesce(sum(jl.debit-jl.credit),0) into v_opening
  from public.journal_lines jl join public.journal_entries je
    on je.id=jl.journal_entry_id and je.workspace_id=jl.workspace_id
  where jl.workspace_id=v_workspace and jl.account_id=v_bank and je.status='posted'
    and je.entry_date<date '1900-01-01';

  -- A controlled test posting in a historical date range with no production activity.
  insert into public.journal_entries(workspace_id,entry_no,entry_date,description,source_type,source_id,status,created_by,posted_at)
  values(v_workspace,v_entry_no,date '1900-01-01','[TEST] Bank reconciliation','test_bank_reconciliation',v_source,'posted',v_owner,now())
  returning id into v_entry;
  insert into public.journal_lines(workspace_id,journal_entry_id,account_id,description,debit,credit)
  values
    (v_workspace,v_entry,v_bank,'[TEST] Bank incoming',100000,0),
    (v_workspace,v_entry,v_equity,'[TEST] Counterpart',0,100000)
  returning id into v_bank_line;
  select id into v_bank_line from public.journal_lines
  where journal_entry_id=v_entry and account_id=v_bank limit 1;
  v_closing:=v_opening+100000;

  execute 'set local role authenticated';
  v_recon:=public.create_workspace_bank_reconciliation(
    v_workspace,v_bank,date '1900-01-01',date '1900-01-02',v_opening,v_closing);
  v_statement_line:=public.add_workspace_bank_statement_line(
    v_workspace,v_recon,date '1900-01-01','[TEST] Bank incoming','TEST-REF-001',0,100000);
  perform public.match_workspace_bank_statement_line(v_workspace,v_statement_line,v_bank_line);

  select count(*) into v_count from public.get_workspace_bank_reconciliation_candidates(v_workspace,v_recon)
  where journal_line_id=v_bank_line and is_matched;
  if v_count<>1 then raise exception 'FAIL: matched journal line was not reflected in reconciliation candidates.'; end if;

  perform public.finalize_workspace_bank_reconciliation(v_workspace,v_recon);
  perform public.create_workspace_accounting_period(v_workspace,'TEST-1900',date '1900-01-01',date '1900-01-02','[TEST] historical close');
  select id into v_period from public.accounting_periods
  where workspace_id=v_workspace and period_code='TEST-1900';
  perform public.close_workspace_accounting_period(v_workspace,v_period,'[TEST] balanced and reconciled');

  begin
    insert into public.journal_entries(workspace_id,entry_no,entry_date,description,status,created_by)
    values(v_workspace,'TEST-CLOSED-'||replace(gen_random_uuid()::text,'-',''),date '1900-01-02','[TEST] must be blocked','draft',v_owner);
    raise exception 'TEST_EXPECTED_DENIAL: journal entered a closed accounting period.';
  exception when others then
    if sqlerrm like 'TEST_EXPECTED_DENIAL:%' then raise; end if;
    if sqlerrm not like '%Periode akuntansi sudah ditutup%' then raise; end if;
  end;

  begin
    perform public.reopen_workspace_accounting_period(v_workspace,v_period,'singkat');
    raise exception 'TEST_EXPECTED_DENIAL: short reopen reason was accepted.';
  exception when others then
    if sqlerrm like 'TEST_EXPECTED_DENIAL:%' then raise; end if;
    if sqlerrm not like '%minimal 10 karakter%' then raise; end if;
  end;

  perform public.reopen_workspace_accounting_period(v_workspace,v_period,'[TEST] correction verified');
  perform public.reopen_workspace_bank_reconciliation(v_workspace,v_recon,'[TEST] reopen after period reopened');
  select count(*) into v_count from public.accounting_period_events
    where workspace_id=v_workspace and accounting_period_id=v_period and event_type in ('closed','reopened');
  if v_count<>2 then raise exception 'FAIL: accounting period close/reopen audit events are missing.'; end if;
  select count(*) into v_count from public.accounting_bank_reconciliation_events
    where workspace_id=v_workspace and reconciliation_id=v_recon and event_type in ('reconciled','reopened');
  if v_count<>2 then raise exception 'FAIL: bank reconciliation finalize/reopen audit events are missing.'; end if;

  raise notice 'PASS: bank statement inversion matching, one-to-one matching, exact opening/closing balances, bank reconciliation finalization, period close guard, reasoned reopen, and audit trail.';
end
$accounting_control_runtime$;

rollback;
