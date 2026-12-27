-- Runtime RLS regression for HRD vs Finance. Dedicated test DB only.
-- Reuses two non-owner membership fixtures and restores them in a rolled-back transaction.
begin;

do $hrd_finance_runtime$
declare
  v_workspace uuid;
  v_owner uuid;
  v_hrd_user uuid;
  v_hrd_old_role text;
  v_finance_user uuid;
  v_finance_old_role text;
  v_employee uuid;
  v_period uuid;
  v_entry uuid;
  v_unitemized_period uuid;
  v_unitemized_entry uuid;
  v_unmapped_period uuid;
  v_unmapped_entry uuid;
  v_journal uuid;
  v_debit_total numeric(16,2);
  v_credit_total numeric(16,2);
  v_salary_account uuid;
  v_count bigint;
  v_code text := 'RLS-' || replace(gen_random_uuid()::text,'-','');
begin
  select workspace_id,user_id into v_workspace,v_owner
  from public.memberships where role='owner'
  order by created_at nulls last limit 1;
  if v_workspace is null then
    raise exception 'TEST BLOCKED: owner workspace fixture is required.';
  end if;

  select user_id,role into v_hrd_user,v_hrd_old_role
  from public.memberships
  where workspace_id=v_workspace and role <> 'owner'
  order by created_at,user_id limit 1;
  select user_id,role into v_finance_user,v_finance_old_role
  from public.memberships
  where workspace_id=v_workspace and role <> 'owner' and user_id <> v_hrd_user
  order by created_at,user_id limit 1;
  if v_hrd_user is null or v_finance_user is null then
    raise exception 'TEST BLOCKED: two non-owner membership fixtures are required to exercise HRD and Finance.';
  end if;

  -- Owner-authorized role setup; all changes and test records roll back below.
  perform set_config('request.jwt.claim.sub',v_owner::text,true);
  perform set_config('request.jwt.claims',
    jsonb_build_object('sub',v_owner::text,'role','authenticated')::text,true);
  update public.memberships set role='hrd'
    where workspace_id=v_workspace and user_id=v_hrd_user;
  update public.memberships set role='finance'
    where workspace_id=v_workspace and user_id=v_finance_user;

  insert into public.hr_employees(workspace_id,employee_code,full_name,employment_status,hire_date,created_by)
  values(v_workspace,v_code,'[TEST] HRD Finance Boundary','active',current_date,v_owner)
  returning id into v_employee;

  insert into public.hr_attendance(workspace_id,employee_id,attendance_date,status,recorded_by)
  values(v_workspace,v_employee,current_date,'present',v_owner);
  insert into public.hr_leave_requests(workspace_id,employee_id,leave_type,start_date,end_date,reason,requested_by)
  values(v_workspace,v_employee,'permission',current_date,current_date,'[TEST] RLS boundary',v_owner);
  insert into public.hr_overtime(workspace_id,employee_id,overtime_date,start_at,end_at,minutes,reason,requested_by)
  values(v_workspace,v_employee,current_date,now()-interval '2 hours',now()-interval '1 hour',60,'[TEST] RLS boundary',v_owner);

  perform public.set_workspace_employee_compensation(v_workspace,v_employee,5000000,current_date,'[TEST] RLS boundary');
  insert into public.hr_payroll_periods(workspace_id,period_code,period_start,period_end,created_by)
  values(v_workspace,v_code,current_date,current_date,v_owner)
  returning id into v_period;
  insert into public.hr_payroll_entries(
    workspace_id,payroll_period_id,employee_id,employee_code_snapshot,employee_name_snapshot,
    base_salary_snapshot,gross_amount,deduction_amount,net_amount
  ) values(v_workspace,v_period,v_employee,v_code,'[TEST] HRD Finance Boundary',5000000,5000000,0,5000000)
  returning id into v_entry;

  execute 'set local role authenticated';

  -- HRD: HR records visible; salary and payroll invisible.
  perform set_config('request.jwt.claim.sub',v_hrd_user::text,true);
  perform set_config('request.jwt.claims',
    jsonb_build_object('sub',v_hrd_user::text,'role','authenticated')::text,true);
  select count(*) into v_count from public.hr_employees where id=v_employee;
  if v_count <> 1 then raise exception 'FAIL: HRD cannot read employee master.'; end if;
  select count(*) into v_count from public.hr_attendance where employee_id=v_employee;
  if v_count <> 1 then raise exception 'FAIL: HRD cannot read attendance.'; end if;
  select count(*) into v_count from public.hr_leave_requests where employee_id=v_employee;
  if v_count <> 1 then raise exception 'FAIL: HRD cannot read leave.'; end if;
  select count(*) into v_count from public.hr_overtime where employee_id=v_employee;
  if v_count <> 1 then raise exception 'FAIL: HRD cannot read overtime.'; end if;
  select count(*) into v_count from public.hr_employee_compensation where employee_id=v_employee;
  if v_count <> 0 then raise exception 'FAIL: HRD can read compensation.'; end if;
  select count(*) into v_count from public.hr_payroll_entries where id=v_entry;
  if v_count <> 0 then raise exception 'FAIL: HRD can read payroll entries.'; end if;
  select count(*) into v_count from public.get_workspace_payroll_employees(v_workspace);
  if v_count <> 0 then raise exception 'FAIL: HRD can use the Finance payroll directory.'; end if;

  -- Finance: payroll and compensation visible; HR master and operations invisible.
  perform set_config('request.jwt.claim.sub',v_finance_user::text,true);
  perform set_config('request.jwt.claims',
    jsonb_build_object('sub',v_finance_user::text,'role','authenticated')::text,true);
  select count(*) into v_count from public.hr_employees where id=v_employee;
  if v_count <> 0 then raise exception 'FAIL: Finance can read HR employee master / PII.'; end if;
  select count(*) into v_count from public.hr_attendance where employee_id=v_employee;
  if v_count <> 0 then raise exception 'FAIL: Finance can read attendance.'; end if;
  select count(*) into v_count from public.hr_leave_requests where employee_id=v_employee;
  if v_count <> 0 then raise exception 'FAIL: Finance can read leave.'; end if;
  select count(*) into v_count from public.hr_overtime where employee_id=v_employee;
  if v_count <> 0 then raise exception 'FAIL: Finance can read overtime.'; end if;
  select count(*) into v_count from public.hr_employee_compensation where employee_id=v_employee;
  if v_count <> 1 then raise exception 'FAIL: Finance cannot read compensation.'; end if;
  select count(*) into v_count from public.hr_payroll_entries where id=v_entry;
  if v_count <> 1 then raise exception 'FAIL: Finance cannot read payroll entries.'; end if;
  select count(*) into v_count from public.get_workspace_payroll_employees(v_workspace)
    where employee_id=v_employee and base_salary=5000000;
  if v_count <> 1 then raise exception 'FAIL: Finance payroll directory did not return minimal employee/salary snapshot.'; end if;

  -- Finance cannot insert or modify HR operations even though it is authenticated.
  begin
    insert into public.hr_attendance(workspace_id,employee_id,attendance_date,status)
    values(v_workspace,v_employee,current_date-1,'present');
    raise exception 'TEST_EXPECTED_DENIAL: Finance inserted HR attendance.';
  exception
    when insufficient_privilege then null;
    when others then
      if sqlerrm like 'TEST_EXPECTED_DENIAL:%' then raise; end if;
      raise;
  end;

  -- Finance must provide a component breakdown that reconciles exactly to the payroll entry.
  begin
    perform public.set_workspace_payroll_entry_items(
      v_workspace,v_entry,
      jsonb_build_array(jsonb_build_object(
        'item_type','earning','item_code','BASE','item_label','Gaji pokok',
        'amount',4999999,'source','manual'
      ))
    );
    raise exception 'TEST_EXPECTED_DENIAL: mismatched payroll components were accepted.';
  exception
    when others then
      if sqlerrm like 'TEST_EXPECTED_DENIAL:%' then raise; end if;
      if sqlerrm not like '%Total komponen tidak cocok%' then raise; end if;
  end;
  perform public.set_workspace_payroll_entry_items(
    v_workspace,v_entry,
    jsonb_build_array(jsonb_build_object(
      'item_type','earning','item_code','BASE','item_label','Gaji pokok',
      'amount',5000000,'source','manual'
    ))
  );
  select count(*) into v_count from public.hr_payroll_items
  where workspace_id=v_workspace and payroll_entry_id=v_entry
    and item_type='earning' and item_code='BASE' and amount=5000000;
  if v_count <> 1 then raise exception 'FAIL: reconciled payroll component was not stored.'; end if;

  -- The database must reject submission if any employee entry lacks itemized components.
  insert into public.hr_payroll_periods(workspace_id,period_code,period_start,period_end,created_by)
  values(v_workspace,v_code||'-EMPTY',current_date,current_date,v_owner)
  returning id into v_unitemized_period;
  insert into public.hr_payroll_entries(
    workspace_id,payroll_period_id,employee_id,employee_code_snapshot,employee_name_snapshot,
    base_salary_snapshot,gross_amount,deduction_amount,net_amount
  ) values(v_workspace,v_unitemized_period,v_employee,v_code,'[TEST] Missing Components',5000000,1000,0,1000)
  returning id into v_unitemized_entry;
  begin
    perform public.submit_workspace_payroll_period(v_workspace,v_unitemized_period);
    raise exception 'TEST_EXPECTED_DENIAL: payroll with missing component breakdown was submitted.';
  exception
    when others then
      if sqlerrm like 'TEST_EXPECTED_DENIAL:%' then raise; end if;
      if sqlerrm not like '%Rincian komponen setiap pegawai harus lengkap%' then raise; end if;
  end;
  select count(*) into v_count from public.hr_payroll_periods
  where id=v_unitemized_period and status='draft';
  if v_count <> 1 then raise exception 'FAIL: rejected unitemized payroll did not remain Draft.'; end if;

  -- A deduction code without an explicit accounting mapping may be submitted,
  -- but must not be marked paid or journal-posted.
  insert into public.hr_payroll_periods(workspace_id,period_code,period_start,period_end,created_by)
  values(v_workspace,v_code||'-UNMAPPED',current_date,current_date,v_owner)
  returning id into v_unmapped_period;
  insert into public.hr_payroll_entries(
    workspace_id,payroll_period_id,employee_id,employee_code_snapshot,employee_name_snapshot,
    base_salary_snapshot,gross_amount,deduction_amount,net_amount
  ) values(v_workspace,v_unmapped_period,v_employee,v_code,'[TEST] Unmapped Deduction',1000000,1000000,100000,900000)
  returning id into v_unmapped_entry;
  perform public.set_workspace_payroll_entry_items(
    v_workspace,v_unmapped_entry,
    jsonb_build_array(
      jsonb_build_object('item_type','earning','item_code','BASE','item_label','Gaji pokok','amount',1000000,'source','manual'),
      jsonb_build_object('item_type','deduction','item_code','LOAN','item_label','Pengembalian pinjaman','amount',100000,'source','manual')
    )
  );
  perform public.submit_workspace_payroll_period(v_workspace,v_unmapped_period);

  -- HRD must not see compensation-linked payroll component values.
  perform set_config('request.jwt.claim.sub',v_hrd_user::text,true);
  perform set_config('request.jwt.claims',
    jsonb_build_object('sub',v_hrd_user::text,'role','authenticated')::text,true);
  select count(*) into v_count from public.hr_payroll_items where payroll_entry_id=v_entry;
  if v_count <> 0 then raise exception 'FAIL: HRD can read payroll component details.'; end if;
  perform set_config('request.jwt.claim.sub',v_finance_user::text,true);
  perform set_config('request.jwt.claims',
    jsonb_build_object('sub',v_finance_user::text,'role','authenticated')::text,true);
  select count(*) into v_count from public.hr_payroll_items where payroll_entry_id=v_entry;
  if v_count <> 1 then raise exception 'FAIL: Finance cannot read reconciled payroll components.'; end if;

  begin
    insert into public.hr_payroll_items(workspace_id,payroll_entry_id,item_type,item_code,item_label,amount)
    values(v_workspace,v_entry,'earning','DIRECT','Direct insert',1);
    raise exception 'TEST_EXPECTED_DENIAL: Finance inserted payroll components outside the guarded RPC.';
  exception
    when insufficient_privilege then null;
    when others then
      if sqlerrm like 'TEST_EXPECTED_DENIAL:%' then raise; end if;
      raise;
  end;

  -- Finance can prepare payroll but cannot view or alter the chart-of-account mappings.
  select id into v_salary_account from public.chart_of_accounts
  where workspace_id=v_workspace and code='5003' and account_type='expense' and is_active;
  select count(*) into v_count from public.accounting_payroll_mappings where workspace_id=v_workspace;
  if v_count<>0 then raise exception 'FAIL: Finance can read Owner/Admin payroll account mappings.'; end if;
  begin
    insert into public.accounting_payroll_mappings(workspace_id,item_type,item_code,account_id)
    values(v_workspace,'earning','FINANCE-ATTEMPT',v_salary_account);
    raise exception 'TEST_EXPECTED_DENIAL: Finance changed payroll account mappings.';
  exception
    when insufficient_privilege then null;
    when others then
      if sqlerrm like 'TEST_EXPECTED_DENIAL:%' then raise; end if;
      raise;
  end;

  -- Finance submits the prepared draft. Submission freezes the detail rows and snapshots totals.
  perform public.submit_workspace_payroll_period(v_workspace,v_period);
  select count(*) into v_count from public.hr_payroll_periods
  where workspace_id=v_workspace and id=v_period and status='review'
    and reviewed_by=v_finance_user and reviewed_entry_count=1
    and reviewed_gross_amount=5000000 and reviewed_deduction_amount=0 and reviewed_net_amount=5000000;
  if v_count <> 1 then raise exception 'FAIL: Finance submission did not create the expected review snapshot.'; end if;

  begin
    perform public.set_workspace_payroll_entry_items(
      v_workspace,v_entry,
      jsonb_build_array(jsonb_build_object(
        'item_type','earning','item_code','BASE','item_label','Gaji pokok',
        'amount',5000000,'source','manual'
      ))
    );
    raise exception 'TEST_EXPECTED_DENIAL: submitted payroll components were modified.';
  exception
    when others then
      if sqlerrm like 'TEST_EXPECTED_DENIAL:%' then raise; end if;
      if sqlerrm not like '%Komponen hanya dapat diubah saat periode payroll masih Draft%' then raise; end if;
  end;

  begin
    update public.hr_payroll_entries set gross_amount=1 where id=v_entry;
    raise exception 'TEST_EXPECTED_DENIAL: Finance modified a submitted payroll entry.';
  exception
    when insufficient_privilege then null;
    when others then
      if sqlerrm like 'TEST_EXPECTED_DENIAL:%' then raise; end if;
      raise;
  end;
  begin
    perform public.approve_workspace_payroll_period(v_workspace,v_period);
    raise exception 'TEST_EXPECTED_DENIAL: Finance approved its own payroll.';
  exception
    when others then
      if sqlerrm like 'TEST_EXPECTED_DENIAL:%' then raise; end if;
      if sqlerrm not like '%Persetujuan payroll hanya dapat dilakukan Owner atau Admin%' then raise; end if;
  end;

  -- A different Admin approves; the Owner (not the approver) records payment.
  execute 'reset role';
  perform set_config('request.jwt.claim.sub',v_owner::text,true);
  perform set_config('request.jwt.claims',
    jsonb_build_object('sub',v_owner::text,'role','authenticated')::text,true);
  update public.memberships set role='admin'
    where workspace_id=v_workspace and user_id=v_hrd_user;
  execute 'set local role authenticated';
  perform set_config('request.jwt.claim.sub',v_hrd_user::text,true);
  perform set_config('request.jwt.claims',
    jsonb_build_object('sub',v_hrd_user::text,'role','authenticated')::text,true);
  perform public.approve_workspace_payroll_period(v_workspace,v_period);
  execute 'reset role';
  perform set_config('request.jwt.claim.sub',v_owner::text,true);
  perform set_config('request.jwt.claims',
    jsonb_build_object('sub',v_owner::text,'role','authenticated')::text,true);
  execute 'set local role authenticated';
  perform public.mark_workspace_payroll_period_paid(v_workspace,v_period);
  select count(*) into v_count from public.hr_payroll_periods
  where workspace_id=v_workspace and id=v_period and status='paid'
    and reviewed_by=v_finance_user and approved_by=v_hrd_user and paid_by=v_owner
    and journal_entry_id is not null;
  if v_count <> 1 then raise exception 'FAIL: payroll maker-checker payment metadata or journal link is invalid.'; end if;
  select journal_entry_id into v_journal from public.hr_payroll_periods
  where workspace_id=v_workspace and id=v_period;

  select count(*) into v_count from public.journal_entries
  where workspace_id=v_workspace and id=v_journal and source_type='payroll'
    and source_id=v_period and status='posted';
  if v_count <> 1 then raise exception 'FAIL: paid payroll must create one posted source journal.'; end if;
  select coalesce(sum(debit),0),coalesce(sum(credit),0)
    into v_debit_total,v_credit_total
  from public.journal_lines where workspace_id=v_workspace and journal_entry_id=v_journal;
  if v_debit_total<>5000000 or v_credit_total<>5000000 then
    raise exception 'FAIL: payroll journal is not balanced at the expected amount (debit %, credit %).',v_debit_total,v_credit_total;
  end if;
  select count(*) into v_count
  from public.journal_lines l join public.chart_of_accounts a
    on a.id=l.account_id and a.workspace_id=l.workspace_id
  where l.workspace_id=v_workspace and l.journal_entry_id=v_journal
    and a.code='5003' and l.debit=5000000 and l.credit=0;
  if v_count<>1 then raise exception 'FAIL: base salary must debit the configured salary expense account.'; end if;
  select count(*) into v_count
  from public.journal_lines l join public.chart_of_accounts a
    on a.id=l.account_id and a.workspace_id=l.workspace_id
  where l.workspace_id=v_workspace and l.journal_entry_id=v_journal
    and a.code='2002' and l.credit=5000000 and l.debit=0;
  if v_count<>1 then raise exception 'FAIL: net payroll must credit the configured payroll payable account.'; end if;
  select count(*) into v_count from public.hr_payroll_audit_log
  where workspace_id=v_workspace and payroll_period_id=v_period
    and event_type in ('submitted','approved','paid');
  if v_count <> 3 then raise exception 'FAIL: payroll lifecycle audit must contain submitted, approved and paid events.'; end if;
  select count(*) into v_count from public.hr_payroll_audit_log
  where workspace_id=v_workspace and payroll_period_id=v_period
    and event_type='paid' and details->>'journal_entry_id'=v_journal::text;
  if v_count<>1 then raise exception 'FAIL: payroll paid audit event must include its journal reference.'; end if;

  -- An unmapped deduction blocks payment atomically; no partial journal or status change.
  execute 'reset role';
  perform set_config('request.jwt.claim.sub',v_owner::text,true);
  perform set_config('request.jwt.claims',jsonb_build_object('sub',v_owner::text,'role','authenticated')::text,true);
  execute 'set local role authenticated';
  perform set_config('request.jwt.claim.sub',v_hrd_user::text,true);
  perform set_config('request.jwt.claims',jsonb_build_object('sub',v_hrd_user::text,'role','authenticated')::text,true);
  perform public.approve_workspace_payroll_period(v_workspace,v_unmapped_period);
  execute 'reset role';
  perform set_config('request.jwt.claim.sub',v_owner::text,true);
  perform set_config('request.jwt.claims',jsonb_build_object('sub',v_owner::text,'role','authenticated')::text,true);
  execute 'set local role authenticated';
  begin
    perform public.mark_workspace_payroll_period_paid(v_workspace,v_unmapped_period);
    raise exception 'TEST_EXPECTED_DENIAL: payroll with unmapped deduction was paid.';
  exception
    when others then
      if sqlerrm like 'TEST_EXPECTED_DENIAL:%' then raise; end if;
      if sqlerrm not like '%komponen payroll yang belum dipetakan%' then raise; end if;
  end;
  select count(*) into v_count from public.hr_payroll_periods
  where workspace_id=v_workspace and id=v_unmapped_period
    and status='approved' and journal_entry_id is null;
  if v_count<>1 then raise exception 'FAIL: failed payroll posting must leave the period approved with no journal link.'; end if;
  select count(*) into v_count from public.journal_entries
  where workspace_id=v_workspace and source_type='payroll' and source_id=v_unmapped_period;
  if v_count<>0 then raise exception 'FAIL: unmapped payroll must not leave a partial journal.'; end if;

  execute 'reset role';
  perform set_config('request.jwt.claim.sub',v_owner::text,true);
  perform set_config('request.jwt.claims',
    jsonb_build_object('sub',v_owner::text,'role','authenticated')::text,true);
  update public.memberships set role=v_hrd_old_role
    where workspace_id=v_workspace and user_id=v_hrd_user;
  update public.memberships set role=v_finance_old_role
    where workspace_id=v_workspace and user_id=v_finance_user;

  raise notice 'PASS: authenticated HRD and Finance roles have isolated runtime access to HR and payroll records.';
end
$hrd_finance_runtime$;

rollback;
