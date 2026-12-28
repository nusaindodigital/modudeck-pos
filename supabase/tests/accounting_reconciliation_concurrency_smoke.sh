#!/usr/bin/env bash
set -euo pipefail

: "${SUPABASE_TEST_DB_URL:?SUPABASE_TEST_DB_URL is required; never use production}"
psql_cmd=(psql "$SUPABASE_TEST_DB_URL" --no-psqlrc --set ON_ERROR_STOP=1 --tuples-only --no-align --quiet)

owner_pair="$("${psql_cmd[@]}" --command "select workspace_id::text || '|' || user_id::text from public.memberships where role='owner' order by created_at nulls last limit 1")"
if [[ -z "$owner_pair" ]]; then
  echo "TEST BLOCKED: owner membership fixture is required."
  exit 1
fi
IFS='|' read -r workspace_id user_id <<< "$owner_pair"

accounts="$("${psql_cmd[@]}" --command "select coalesce((select id::text from public.chart_of_accounts where workspace_id='$workspace_id'::uuid and code='1002' and is_active limit 1),'') || '|' || coalesce((select id::text from public.chart_of_accounts where workspace_id='$workspace_id'::uuid and code='3001' and is_active limit 1),'')")"
IFS='|' read -r bank_id equity_id <<< "$accounts"
if [[ -z "$bank_id" || -z "$equity_id" ]]; then
  echo "TEST BLOCKED: active Bank (1002) and Equity (3001) accounts are required."
  exit 1
fi

tag="RECON-RACE-$(date +%s)-$RANDOM"
entry_id=""
bank_line_id=""
recon_id=""
writer_log="$(mktemp)"
finalizer_log="$(mktemp)"
writer_status_file="$(mktemp)"

cleanup() {
  if [[ -n "$recon_id" ]]; then
    "${psql_cmd[@]}" --command "delete from public.accounting_bank_reconciliations where id='$recon_id'::uuid" >/dev/null 2>&1 || true
  fi
  if [[ -n "$entry_id" ]]; then
    "${psql_cmd[@]}" --command "delete from public.journal_lines where journal_entry_id='$entry_id'::uuid; delete from public.journal_entries where id='$entry_id'::uuid" >/dev/null 2>&1 || true
  fi
  rm -f "$writer_log" "$finalizer_log" "$writer_status_file"
}
trap cleanup EXIT

entry_id="$("${psql_cmd[@]}" --command "insert into public.journal_entries(workspace_id,entry_no,entry_date,description,status,created_by,posted_at) values('$workspace_id'::uuid,'$tag',date '1892-02-02','[TEST] $tag','posted','$user_id'::uuid,now()) returning id")"
bank_line_id="$("${psql_cmd[@]}" --command "insert into public.journal_lines(workspace_id,journal_entry_id,account_id,description,debit,credit) values('$workspace_id'::uuid,'$entry_id'::uuid,'$bank_id'::uuid,'[TEST] $tag bank',100,0) returning id")"
"${psql_cmd[@]}" --command "insert into public.journal_lines(workspace_id,journal_entry_id,account_id,description,debit,credit) values('$workspace_id'::uuid,'$entry_id'::uuid,'$equity_id'::uuid,'[TEST] $tag counterpart',0,100)" >/dev/null
recon_id="$("${psql_cmd[@]}" --command "insert into public.accounting_bank_reconciliations(workspace_id,account_id,period_start,period_end,statement_opening_balance,statement_closing_balance,created_by) values('$workspace_id'::uuid,'$bank_id'::uuid,date '1892-02-01',date '1892-02-28',0,0,'$user_id'::uuid) returning id")"

# Session A takes the same exclusive row lock used by finalization, then commits
# the finalized state. Session B attempts a real journal-line UPDATE whose trigger
# must acquire FOR SHARE on this reconciliation row and reject after A commits.
(
  "${psql_cmd[@]}" --command "begin; select id from public.accounting_bank_reconciliations where id='$recon_id'::uuid for update; select pg_sleep(8); update public.accounting_bank_reconciliations set status='reconciled',reconciled_by='$user_id'::uuid,reconciled_at=now() where id='$recon_id'::uuid; commit" >"$finalizer_log" 2>&1
) &
finalizer_pid=$!
sleep 0.25

(
  set +e
  PGAPPNAME="${tag}-writer" "${psql_cmd[@]}" --command "set lock_timeout='10s'; update public.journal_lines set description=description || ' [race-write]' where id='$bank_line_id'::uuid" >"$writer_log" 2>&1
  echo "$?" >"$writer_status_file"
) &
writer_pid=$!

# Prove that PostgreSQL reports the writer waiting on a lock while the
# finalizer still holds its transaction open. A late writer that merely sees
# an already-finalized row must not make this concurrency test pass.
lock_wait_seen=0
for _ in $(seq 1 50); do
  waiting="$( "${psql_cmd[@]}" --command "select count(*) from pg_stat_activity where application_name='$tag-writer' and state='active' and wait_event_type='Lock' and query ilike '%journal_lines%'")"
  if [[ "$waiting" -gt 0 ]]; then
    lock_wait_seen=1
    break
  fi
  sleep 0.1
done

wait "$finalizer_pid"
wait "$writer_pid" || true
if [[ ! -s "$writer_status_file" ]]; then
  echo "FAIL: writer session did not report an exit status."
  cat "$writer_log"
  exit 1
fi
writer_status="$(cat "$writer_status_file")"
if [[ "$lock_wait_seen" -ne 1 ]]; then
  echo "FAIL: did not observe the independent writer blocked on a PostgreSQL lock before finalization committed."
  cat "$writer_log"
  exit 1
fi

if [[ "$writer_status" -eq 0 ]]; then
  echo "FAIL: journal writer unexpectedly committed after reconciliation finalization."
  cat "$writer_log"
  exit 1
fi
if ! grep -Eqi 'rekonsiliasi bank final|sudah direkonsiliasi|Buka kembali rekonsiliasi' "$writer_log"; then
  echo "FAIL: writer failed for an unexpected reason."
  cat "$writer_log"
  exit 1
fi

final_state="$("${psql_cmd[@]}" --command "select r.status || '|' || jl.description from public.accounting_bank_reconciliations r cross join public.journal_lines jl where r.id='$recon_id'::uuid and jl.id='$bank_line_id'::uuid")"
expected_state="reconciled|[TEST] $tag bank"
if [[ "$final_state" != "$expected_state" ]]; then
  echo "FAIL: final state is unexpected: $final_state"
  exit 1
fi

echo "PASS: two independent PostgreSQL sessions overlapped; pg_stat_activity confirmed the journal writer waiting on a PostgreSQL lock before finalization committed, then the writer was rejected without changing the journal."
