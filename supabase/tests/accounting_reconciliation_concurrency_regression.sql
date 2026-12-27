-- MODUDECK POS 035: regression contract for journal/reconciliation write fencing.
-- Runs against the dedicated database after migrations 032 and 035.
do $$
declare
  v_guard text;
  v_finalize text;
  v_match text;
  v_share_locks integer;
begin
  select pg_get_functiondef('public.guard_closed_accounting_period_journal()'::regprocedure)
    into v_guard;
  select pg_get_functiondef('public.finalize_workspace_bank_reconciliation(uuid,uuid)'::regprocedure)
    into v_finalize;
  select pg_get_functiondef('public.match_workspace_bank_statement_line(uuid,uuid,uuid)'::regprocedure)
    into v_match;

  select count(*) into v_share_locks
  from regexp_matches(v_guard,'for[[:space:]]+share[[:space:]]+of[[:space:]]+r','gi');

  if v_share_locks < 4 then
    raise exception 'Journal guard must take reconciliation row share locks for old/new journal entry and journal line mutations; found %.',v_share_locks;
  end if;
  if position('r.status=''reconciled''' in lower(v_guard))>0 then
    raise exception 'Journal guard must lock draft reconciliations too; status filtering in the locking query can reopen the finalization race.';
  end if;
  if position('for update' in lower(v_finalize))=0 then
    raise exception 'Finalization must exclusively lock the reconciliation row.';
  end if;
  if position('for update' in lower(v_match))=0 then
    raise exception 'Matching must lock the reconciliation row before mutating statement rows.';
  end if;

  raise notice 'PASS: journal mutations share-lock draft/final reconciliations; finalization takes an exclusive row lock; match operations retain reconciliation locking.';
end;
$$;
