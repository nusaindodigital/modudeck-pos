-- MODUDECK: read-only accounting integrity audit.
-- Fails the CI job if core ledger invariants are violated. No data is modified.

do $audit$
declare
  v_unbalanced bigint;
  v_empty bigint;
  v_missing_sale bigint;
  v_missing_expense bigint;
  v_missing_sale_reversal bigint;
  v_missing_expense_reversal bigint;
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
    and not exists(select 1 from public.journal_lines jl where jl.journal_entry_id=je.id and jl.workspace_id=je.workspace_id);
  if v_empty > 0 then
    raise exception 'ACCOUNTING AUDIT FAIL: % draft journals have no lines.',v_empty;
  end if;

  -- Active source transactions must have exactly one posted source journal.
  select count(*) into v_missing_sale
  from public.sales s
  where s.status='completed'
    and not exists(select 1 from public.journal_entries je
      where je.workspace_id=s.workspace_id and je.source_type='sale'
        and je.source_id=s.id and je.status in ('posted','reversed'));

  select count(*) into v_missing_expense
  from public.expenses e
  where e.status='active'
    and not exists(select 1 from public.journal_entries je
      where je.workspace_id=e.workspace_id and je.source_type='expense'
        and je.source_id=e.id and je.status in ('posted','reversed'));

  if v_missing_sale > 0 or v_missing_expense > 0 then
    raise exception 'ACCOUNTING AUDIT FAIL: active sales without journal %, active expenses without journal %.',
      v_missing_sale,v_missing_expense;
  end if;

  -- If a source journal exists for a voided transaction, it must have one reversal.
  select count(*) into v_missing_sale_reversal
  from public.sales s
  where s.status='voided'
    and exists(select 1 from public.journal_entries src
      where src.workspace_id=s.workspace_id and src.source_type='sale' and src.source_id=s.id)
    and not exists(select 1 from public.journal_entries rev
      where rev.workspace_id=s.workspace_id and rev.source_type='sale_void' and rev.source_id=s.id
        and rev.status='posted');

  select count(*) into v_missing_expense_reversal
  from public.expenses e
  where e.status='voided'
    and exists(select 1 from public.journal_entries src
      where src.workspace_id=e.workspace_id and src.source_type='expense' and src.source_id=e.id)
    and not exists(select 1 from public.journal_entries rev
      where rev.workspace_id=e.workspace_id and rev.source_type='expense_void' and rev.source_id=e.id
        and rev.status='posted');

  if v_missing_sale_reversal > 0 or v_missing_expense_reversal > 0 then
    raise exception 'ACCOUNTING AUDIT FAIL: voided sales missing reversal %, voided expenses missing reversal %.',
      v_missing_sale_reversal,v_missing_expense_reversal;
  end if;

  -- Each workspace must have the minimum system accounts required by automated posting.
  select count(*) into v_missing_accounts
  from public.workspaces w
  where exists (
    select required.code
    from (values ('1001'),('1002'),('1004'),('4001'),('5001'),('5002')) as required(code)
    where not exists(select 1 from public.chart_of_accounts coa
      where coa.workspace_id=w.id and coa.code=required.code and coa.is_active)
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

  raise notice 'PASS: ledger balance, non-empty journals, active source coverage, void reversals, required COA, and source uniqueness.';
end
$audit$;
