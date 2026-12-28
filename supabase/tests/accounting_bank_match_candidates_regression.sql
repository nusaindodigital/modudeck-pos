-- MODUDECK POS 034: bank candidate RPC security, scope, and runtime behavior.
-- Dedicated test database only. All fixture writes are rolled back.
begin;

do $contract$
declare d text;
begin
  if not has_function_privilege('authenticated','public.get_workspace_bank_reconciliation_candidates(uuid,uuid)','EXECUTE') then
    raise exception 'Authenticated candidate RPC execution grant is missing.';
  end if;
  if has_function_privilege('anon','public.get_workspace_bank_reconciliation_candidates(uuid,uuid)','EXECUTE') then
    raise exception 'Anonymous candidate RPC execution must be revoked.';
  end if;
  if exists(select 1 from aclexplode(coalesce(
    (select proacl from pg_proc where oid='public.get_workspace_bank_reconciliation_candidates(uuid,uuid)'::regprocedure),
    acldefault('f',(select proowner from pg_proc where oid='public.get_workspace_bank_reconciliation_candidates(uuid,uuid)'::regprocedure))
  )) a where a.grantee=0 and a.privilege_type='EXECUTE') then
    raise exception 'PUBLIC candidate RPC execution must be revoked.';
  end if;
  select pg_get_functiondef('public.get_workspace_bank_reconciliation_candidates(uuid,uuid)'::regprocedure) into d;
  if position('is_workspace_admin' in d)=0 or position('jl.workspace_id' in d)=0 or position('r.account_id' in d)=0 then
    raise exception 'Candidate RPC must enforce workspace and bank account isolation.';
  end if;
  if position('posted' in d)=0 or position('r.period_start' in d)=0 or position('r.period_end' in d)=0 then
    raise exception 'Candidate RPC must restrict candidates to posted journals within the reconciliation period.';
  end if;
  if position('jl.debit' in d)=0 or position('jl.credit' in d)=0
    or position('jl.debit>0' in d)=0 or position('jl.credit>0' in d)=0 then
    raise exception 'Candidate RPC must restrict to one-sided debit or credit lines.';
  end if;
end;
$contract$;

do $runtime$
declare
  v_workspace uuid; v_owner uuid; v_bank uuid; v_equity uuid; v_cash uuid;
  v_recon uuid; v_statement_in uuid; v_statement_duplicate uuid; v_statement_out uuid;
  v_statement_wrong_direction uuid; v_statement_wrong_account uuid;
  v_line_in uuid; v_line_out uuid; v_line_wrong_direction uuid; v_line_wrong_account uuid;
  v_line_outside uuid; v_line_draft uuid; v_entry uuid; v_count bigint; v_matched boolean;
  v_item record; v_target_account uuid; v_target_debit numeric; v_target_credit numeric;
  v_status text; v_date date; v_tag text;
begin
  select workspace_id,user_id into v_workspace,v_owner
  from public.memberships where role='owner' order by created_at nulls last limit 1;
  if v_workspace is null then raise exception 'TEST BLOCKED: owner workspace fixture is required.'; end if;
  select id into v_bank from public.chart_of_accounts
    where workspace_id=v_workspace and code='1002' and account_type='asset' and normal_balance='debit' and is_active;
  select id into v_cash from public.chart_of_accounts
    where workspace_id=v_workspace and code='1001' and account_type='asset' and normal_balance='debit' and is_active;
  select id into v_equity from public.chart_of_accounts
    where workspace_id=v_workspace and code='3001' and account_type='equity' and is_active;
  if v_bank is null or v_cash is null or v_equity is null then
    raise exception 'TEST BLOCKED: active Bank 1002, Cash 1001, and Equity 3001 accounts are required.';
  end if;

  perform set_config('request.jwt.claim.sub',v_owner::text,true);
  perform set_config('request.jwt.claims',jsonb_build_object('sub',v_owner::text,'role','authenticated')::text,true);

  -- Distinct runtime cases: valid incoming/outgoing, reverse direction, wrong account,
  -- outside period, and draft. The two-sided counterpart keeps each journal balanced.
  for v_item in
    select * from (values
      ('VALID-IN'::text, v_bank, 125000::numeric, 0::numeric, 'posted'::text, date '1891-01-02'),
      ('VALID-OUT', v_bank, 0, 45000, 'posted', date '1891-01-03'),
      ('WRONG-DIRECTION', v_bank, 0, 125000, 'posted', date '1891-01-02'),
      ('WRONG-ACCOUNT', v_cash, 125000, 0, 'posted', date '1891-01-02'),
      ('OUTSIDE-PERIOD', v_bank, 70000, 0, 'posted', date '1891-01-06'),
      ('DRAFT-JOURNAL', v_bank, 90000, 0, 'draft', date '1891-01-02')
    ) as cases(tag,account_id,debit,credit,status,entry_date)
  loop
    v_tag:=v_item.tag; v_target_account:=v_item.account_id;
    v_target_debit:=v_item.debit; v_target_credit:=v_item.credit;
    v_status:=v_item.status; v_date:=v_item.entry_date;
    insert into public.journal_entries(workspace_id,entry_no,entry_date,description,status,created_by,posted_at)
    values(v_workspace,'TEST-CAND-'||v_tag||'-'||replace(gen_random_uuid()::text,'-',''),
      v_date,'[TEST] '||v_tag,v_status,v_owner,case when v_status='posted' then now() else null end)
    returning id into v_entry;
    insert into public.journal_lines(workspace_id,journal_entry_id,account_id,description,debit,credit)
    values(v_workspace,v_entry,v_target_account,'[TEST] '||v_tag,v_target_debit,v_target_credit)
    returning id into v_line_in;
    insert into public.journal_lines(workspace_id,journal_entry_id,account_id,description,debit,credit)
    values(v_workspace,v_entry,v_equity,'[TEST] Counterpart '||v_tag,v_target_credit,v_target_debit);

    if v_tag='VALID-IN' then v_line_in:=v_line_in;
    elsif v_tag='VALID-OUT' then v_line_out:=v_line_in;
    elsif v_tag='WRONG-DIRECTION' then v_line_wrong_direction:=v_line_in;
    elsif v_tag='WRONG-ACCOUNT' then v_line_wrong_account:=v_line_in;
    elsif v_tag='OUTSIDE-PERIOD' then v_line_outside:=v_line_in;
    elsif v_tag='DRAFT-JOURNAL' then v_line_draft:=v_line_in;
    end if;
  end loop;
  v_line_in:=v_line_in; -- overwritten below with the stable VALID-IN id lookup
  select jl.id into v_line_in from public.journal_lines jl
  join public.journal_entries je on je.id=jl.journal_entry_id
  where je.workspace_id=v_workspace and je.description='[TEST] VALID-IN' and jl.account_id=v_bank
    and je.entry_date=date '1891-01-02' order by je.created_at desc limit 1;

  execute 'set local role authenticated';
  v_recon:=public.create_workspace_bank_reconciliation(
    v_workspace,v_bank,date '1891-01-01',date '1891-01-05',0,0);

  select count(*) into v_count
  from public.get_workspace_bank_reconciliation_candidates(v_workspace,v_recon);
  if v_count<>3 then
    raise exception 'FAIL: expected exactly 3 posted, in-period, same-bank, one-sided candidates; found %.',v_count;
  end if;
  if not exists(select 1 from public.get_workspace_bank_reconciliation_candidates(v_workspace,v_recon) c
    where c.journal_line_id=v_line_in and c.debit=125000 and c.credit=0)
    or not exists(select 1 from public.get_workspace_bank_reconciliation_candidates(v_workspace,v_recon) c
    where c.journal_line_id=v_line_out and c.debit=0 and c.credit=45000)
    or not exists(select 1 from public.get_workspace_bank_reconciliation_candidates(v_workspace,v_recon) c
    where c.journal_line_id=v_line_wrong_direction and c.debit=0 and c.credit=125000) then
    raise exception 'FAIL: expected valid in-period bank candidates were not returned.';
  end if;
  if exists(select 1 from public.get_workspace_bank_reconciliation_candidates(v_workspace,v_recon) c
    where c.journal_line_id in (v_line_wrong_account,v_line_outside,v_line_draft)) then
    raise exception 'FAIL: wrong-account, out-of-period, or draft journal leaked into candidates.';
  end if;

  v_statement_in:=public.add_workspace_bank_statement_line(
    v_workspace,v_recon,date '1891-01-02','[TEST] Incoming','TEST-IN',0,125000);
  perform public.match_workspace_bank_statement_line(v_workspace,v_statement_in,v_line_in);
  select c.is_matched into v_matched from public.get_workspace_bank_reconciliation_candidates(v_workspace,v_recon) c
    where c.journal_line_id=v_line_in;
  if v_matched is distinct from true then raise exception 'FAIL: matched journal line is not flagged as matched.'; end if;

  v_statement_duplicate:=public.add_workspace_bank_statement_line(
    v_workspace,v_recon,date '1891-01-02','[TEST] Duplicate incoming','TEST-IN-DUP',0,125000);
  begin
    perform public.match_workspace_bank_statement_line(v_workspace,v_statement_duplicate,v_line_in);
    raise exception 'TEST_EXPECTED_DENIAL: a journal line was matched to two statement rows.';
  exception when others then
    if sqlerrm like 'TEST_EXPECTED_DENIAL:%' then raise; end if;
    if sqlerrm not like '%sudah dicocokkan%' then raise; end if;
  end;

  v_statement_out:=public.add_workspace_bank_statement_line(
    v_workspace,v_recon,date '1891-01-03','[TEST] Outgoing','TEST-OUT',45000,0);
  perform public.match_workspace_bank_statement_line(v_workspace,v_statement_out,v_line_out);

  v_statement_wrong_direction:=public.add_workspace_bank_statement_line(
    v_workspace,v_recon,date '1891-01-02','[TEST] Direction mismatch','TEST-DIR',0,125000);
  begin
    perform public.match_workspace_bank_statement_line(v_workspace,v_statement_wrong_direction,v_line_wrong_direction);
    raise exception 'TEST_EXPECTED_DENIAL: bank statement direction mismatch was accepted.';
  exception when others then
    if sqlerrm like 'TEST_EXPECTED_DENIAL:%' then raise; end if;
    if sqlerrm not like '%Nominal mutasi rekening koran tidak sama%' then raise; end if;
  end;

  v_statement_wrong_account:=public.add_workspace_bank_statement_line(
    v_workspace,v_recon,date '1891-01-02','[TEST] Account mismatch','TEST-ACC',0,125000);
  begin
    perform public.match_workspace_bank_statement_line(v_workspace,v_statement_wrong_account,v_line_wrong_account);
    raise exception 'TEST_EXPECTED_DENIAL: a journal line from another account was accepted.';
  exception when others then
    if sqlerrm like 'TEST_EXPECTED_DENIAL:%' then raise; end if;
    if sqlerrm not like '%bukan mutasi terposting%' then raise; end if;
  end;

  begin
    perform public.match_workspace_bank_statement_line(v_workspace,v_statement_wrong_account,v_line_outside);
    raise exception 'TEST_EXPECTED_DENIAL: an out-of-period journal was accepted.';
  exception when others then
    if sqlerrm like 'TEST_EXPECTED_DENIAL:%' then raise; end if;
    if sqlerrm not like '%bukan mutasi terposting%' then raise; end if;
  end;
  begin
    perform public.match_workspace_bank_statement_line(v_workspace,v_statement_wrong_account,v_line_draft);
    raise exception 'TEST_EXPECTED_DENIAL: a draft journal was accepted.';
  exception when others then
    if sqlerrm like 'TEST_EXPECTED_DENIAL:%' then raise; end if;
    if sqlerrm not like '%bukan mutasi terposting%' then raise; end if;
  end;

  begin
    perform public.get_workspace_bank_reconciliation_candidates(gen_random_uuid(),v_recon);
    raise exception 'TEST_EXPECTED_DENIAL: cross-workspace candidate access was accepted.';
  exception when others then
    if sqlerrm like 'TEST_EXPECTED_DENIAL:%' then raise; end if;
    if sqlerrm not like '%Hanya Owner atau Admin%' then raise; end if;
  end;

  execute 'reset role';
  raise notice 'PASS: candidate workspace/account/period/status scope, incoming/outgoing direction, one-to-one matching, matched-state reporting, and RPC authorization.';
end;
$runtime$;

rollback;
