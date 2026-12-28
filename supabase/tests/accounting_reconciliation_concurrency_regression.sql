-- MODUDECK POS 035: regression contract for journal/reconciliation write fencing.
-- Runs against the disposable local database after migrations 032 and 035.
-- This verifies lock coverage, not a true two-session race; the latter remains a
-- separate integration test requirement.
do $$
declare
  v_guard text;
  v_finalize text;
  v_match text;
  v_share_locks integer;
  v_lock_all_sites integer;
  v_ordered_lock_sites integer;
begin
  select pg_get_functiondef('public.guard_closed_accounting_period_journal()'::regprocedure)
    into v_guard;
  select pg_get_functiondef('public.finalize_workspace_bank_reconciliation(uuid,uuid)'::regprocedure)
    into v_finalize;
  select pg_get_functiondef('public.match_workspace_bank_statement_line(uuid,uuid,uuid)'::regprocedure)
    into v_match;

  select count(*) into v_share_locks
  from regexp_matches(v_guard,'for[[:space:]]+share[[:space:]]+of[[:space:]]+r','gi');

  select count(*) into v_lock_all_sites
  from regexp_matches(v_guard,'perform[[:space:]]+r\.id','gi');

  select count(*) into v_ordered_lock_sites
  from regexp_matches(v_guard,'order[[:space:]]+by[[:space:]]+r\.id','gi');

  if v_share_locks < 4 or v_lock_all_sites < 4 or v_ordered_lock_sites < 4 then
    raise exception 'Journal guard must share-lock every matching reconciliation for old/new journal entry and journal line mutations; locks %, all-row lock sites %, deterministic lock orders %.',v_share_locks,v_lock_all_sites,v_ordered_lock_sites;
  end if;
  if position('limit 1' in lower(v_guard))>0 then
    raise exception 'Journal guard must not limit its lock query to one reconciliation row.';
  end if;
  if position('r.status=''reconciled''' in lower(v_guard))=0 then
    raise exception 'Journal guard must reject writes against reconciliations that are already final.';
  end if;
  if position('for update' in lower(v_finalize))=0 then
    raise exception 'Finalization must exclusively lock the reconciliation row.';
  end if;
  if position('for update' in lower(v_match))=0 then
    raise exception 'Match operations must lock the reconciliation row before mutating statement rows.';
  end if;

  raise notice 'PASS: journal mutations share-lock all matching draft/final reconciliations; finalized rows reject writes; finalization and matching retain exclusive reconciliation locks.';
end;
$$;
