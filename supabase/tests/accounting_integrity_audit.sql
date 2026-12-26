-- MODUDECK: read-only accounting integrity audit.
-- Fails CI when source transactions and the general ledger disagree.
-- This script is read-only: it does not repair or rewrite accounting history.

do $audit$
declare
  v_unbalanced bigint;
  v_empty bigint;
  v_missing_sale bigint;
  v_missing_expense bigint;
  v_bad_sale_reversal bigint;
  v_bad_expense_reversal bigint;
  v_bad_reversal_lines bigint;
  v_orphan_reversals bigint;
  v_missing_accounts bigint;
  v_duplicate_sources bigint;
begin
  -- Every posted or reversed journal must contain lines and balance exactly.
  select count(*) into v_unbalanced
  from public.journal_entries je
  left join (
    select journal_entry_id, workspace_id,
      coalesce(sum(debit),0) as debit_total,
      coalesce(sum(credit),0) as credit_total,
      count(*) as line_count
    from public.journal_lines
    group by journal_entry_id, workspace_id
  ) jl on jl.journal_entry_id=je.id and jl.workspace_id=je.workspace_id
  where je.status in ('posted','reversed')
    and (coalesce(jl.line_count,0)=0 or jl.debit_total <> jl.credit_total);

  if v_unbalanced > 0 then
    raise exception 'ACCOUNTING AUDIT FAIL: % posted/reversed journals are empty or unbalanced.',v_unbalanced;
  end if;

  select count(*) into v_empty
  from public.journal_entries je
  where je.status='draft'
    and not exists (
      select 1 from public.journal_lines jl
      where jl.journal_entry_id=je.id and jl.workspace_id=je.workspace_id
    );
  if v_empty > 0 then
    raise exception 'ACCOUNTING AUDIT FAIL: % draft journals have no lines.',v_empty;
  end if;

  -- An active source transaction must have exactly one POSTED source journal.
  -- A reversed journal must never satisfy the active-transaction requirement.
  select count(*) into v_missing_sale
  from public.sales s
  where s.status='completed'
    and (
      select count(*) from public.journal_entries je
      where je.workspace_id=s.workspace_id
        and je.source_type='sale' and je.source_id=s.id and je.status='posted'
    ) <> 1;

  select count(*) into v_missing_expense
  from public.expenses e
  where e.status='active'
    and (
      select count(*) from public.journal_entries je
      where je.workspace_id=e.workspace_id
        and je.source_type='expense' and je.source_id=e.id and je.status='posted'
    ) <> 1;

  if v_missing_sale > 0 or v_missing_expense > 0 then
    raise exception 'ACCOUNTING AUDIT FAIL: active sales without exactly one posted journal %, active expenses without exactly one posted journal %.',
      v_missing_sale,v_missing_expense;
  end if;

  -- If a voided source has a source journal, the original must be reversed
  -- and exactly one posted reversal must exist.
  select count(*) into v_bad_sale_reversal
  from public.sales s
  where s.status='voided'
    and exists (
      select 1 from public.journal_entries src
      where src.workspace_id=s.workspace_id
        and src.source_type='sale' and src.source_id=s.id
    )
    and (
      (select count(*) from public.journal_entries src
       where src.workspace_id=s.workspace_id and src.source_type='sale'
         and src.source_id=s.id and src.status='reversed') <> 1
      or
      (select count(*) from public.journal_entries rev
       where rev.workspace_id=s.workspace_id and rev.source_type='sale_void'
         and rev.source_id=s.id and rev.status='posted') <> 1
    );

  select count(*) into v_bad_expense_reversal
  from public.expenses e
  where e.status='voided'
    and exists (
      select 1 from public.journal_entries src
      where src.workspace_id=e.workspace_id
        and src.source_type='expense' and src.source_id=e.id
    )
    and (
      (select count(*) from public.journal_entries src
       where src.workspace_id=e.workspace_id and src.source_type='expense'
         and src.source_id=e.id and src.status='reversed') <> 1
      or
      (select count(*) from public.journal_entries rev
       where rev.workspace_id=e.workspace_id and rev.source_type='expense_void'
         and rev.source_id=e.id and rev.status='posted') <> 1
    );

  if v_bad_sale_reversal > 0 or v_bad_expense_reversal > 0 then
    raise exception 'ACCOUNTING AUDIT FAIL: voided sales with invalid reversal %, voided expenses with invalid reversal %.',
      v_bad_sale_reversal,v_bad_expense_reversal;
  end if;

  -- Every posted reversal must point to exactly one reversed source journal.
  select count(*) into v_orphan_reversals
  from public.journal_entries rev
  where rev.status='posted'
    and rev.source_type in ('sale_void','expense_void')
    and (
      (select count(*) from public.journal_entries src
       where src.workspace_id=rev.workspace_id
         and src.source_type=case when rev.source_type='sale_void' then 'sale' else 'expense' end
         and src.source_id=rev.source_id and src.status='reversed') <> 1
    );
  if v_orphan_reversals > 0 then
    raise exception 'ACCOUNTING AUDIT FAIL: % posted reversal journals have no unique reversed source.',v_orphan_reversals;
  end if;

  -- A reversal must invert the original journal per account, not merely balance.
  with reversal_pairs as (
    select rev.id as reversal_id, src.id as source_id
    from public.journal_entries rev
    join public.journal_entries src
      on src.workspace_id=rev.workspace_id
     and src.source_id=rev.source_id
     and src.source_type=case when rev.source_type='sale_void' then 'sale' else 'expense' end
     and src.status='reversed'
    where rev.status='posted'
      and rev.source_type in ('sale_void','expense_void')
  )
  select count(*) into v_bad_reversal_lines
  from reversal_pairs p
  where exists (
    select 1
    from (
      select
        coalesce(src.account_id,rev.account_id) as account_id,
        coalesce(src.credit_total,0) as expected_debit,
        coalesce(src.debit_total,0) as expected_credit,
        coalesce(rev.debit_total,0) as actual_debit,
        coalesce(rev.credit_total,0) as actual_credit
      from (
        select account_id,sum(debit) as debit_total,sum(credit) as credit_total
        from public.journal_lines
        where journal_entry_id=p.source_id
        group by account_id
      ) src
      full join (
        select account_id,sum(debit) as debit_total,sum(credit) as credit_total
        from public.journal_lines
        where journal_entry_id=p.reversal_id
        group by account_id
      ) rev using(account_id)
    ) comparison
    where comparison.expected_debit <> comparison.actual_debit
       or comparison.expected_credit <> comparison.actual_credit
  );

  if v_bad_reversal_lines > 0 then
    raise exception 'ACCOUNTING AUDIT FAIL: % reversal journals do not exactly invert source balances by account.',v_bad_reversal_lines;
  end if;

  -- Every workspace must have the minimum system accounts required by posting.
  select count(*) into v_missing_accounts
  from public.workspaces w
  where exists (
    select required.code
    from (values ('1001'),('1002'),('1004'),('4001'),('5001'),('5002')) as required(code)
    where not exists (
      select 1 from public.chart_of_accounts coa
      where coa.workspace_id=w.id and coa.code=required.code and coa.is_active
    )
  );

  if v_missing_accounts > 0 then
    raise exception 'ACCOUNTING AUDIT FAIL: % workspaces are missing required active system accounts.',v_missing_accounts;
  end if;

  -- Defensive duplicate-source check (the unique index should already prevent this).
  select count(*) into v_duplicate_sources
  from (
    select workspace_id,source_type,source_id
    from public.journal_entries
    where source_type is not null and source_id is not null
    group by workspace_id,source_type,source_id
    having count(*) > 1
  ) duplicates;

  if v_duplicate_sources > 0 then
    raise exception 'ACCOUNTING AUDIT FAIL: % duplicate journal source keys found.',v_duplicate_sources;
  end if;

  raise notice 'PASS: balanced journals, active source coverage, exact void reversals, per-account reversal matching, required COA, and source uniqueness.';
end
$audit$;
