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

# Recover only fixtures bearing this test's explicit SKU marker. A shift is
# considered part of a failed fixture only if it opened within two minutes
# after that marked product and has no remaining sales or expenses.
cleanup_stale_sql=$(cat <<'SQL'
do $cleanup$
declare
  p record;
begin
  for p in
    select id,workspace_id,created_at
    from public.products
    where sku like 'CONCURRENCY-%'
  loop
    delete from public.journal_lines
    where journal_entry_id in (
      select id from public.journal_entries
      where source_type in ('sale','sale_void')
        and source_id in (
          select si.sale_id from public.sale_items si where si.product_id=p.id
        )
    );
    delete from public.journal_entries
    where source_type in ('sale','sale_void')
      and source_id in (
        select si.sale_id from public.sale_items si where si.product_id=p.id
      );
    delete from public.sales
    where id in (select si.sale_id from public.sale_items si where si.product_id=p.id);
    delete from public.products where id=p.id;

    delete from public.cash_shifts
    where workspace_id=p.workspace_id
      and status='open'
      and opening_cash=0
      and opened_at >= p.created_at
      and opened_at < p.created_at + interval '2 minutes'
      and not exists (
        select 1 from public.sales s where s.shift_id=cash_shifts.id
      )
      and not exists (
        select 1 from public.expenses e where e.shift_id=cash_shifts.id
      );
    delete from public.activity_audit_log
    where record_id=p.id
       or record_id in (
         select id from public.cash_shifts
         where workspace_id=p.workspace_id
           and status='open'
           and opening_cash=0
           and opened_at >= p.created_at
           and opened_at < p.created_at + interval '2 minutes'
       );
  end loop;
end
$cleanup$;
SQL
)
"${psql_cmd[@]}" --command "$cleanup_stale_sql" >/dev/null

sku="CONCURRENCY-$(date +%s)-$RANDOM"
product_id=""
shift_id=""
created_shift="false"
started_at="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
out1="$(mktemp)"
out2="$(mktemp)"

cleanup() {
  if [[ -n "$product_id" ]]; then
    sale_ids="$("${psql_cmd[@]}" --command "select id::text from public.sales where id in (select sale_id from public.sale_items where product_id='$product_id'::uuid)" 2>/dev/null || true)"
    if [[ -n "$sale_ids" ]]; then
      while IFS= read -r sale_id; do
        [[ -z "$sale_id" ]] && continue
        "${psql_cmd[@]}" --command "delete from public.journal_lines where journal_entry_id in (select id from public.journal_entries where source_id='$sale_id'::uuid and source_type in ('sale','sale_void')); delete from public.journal_entries where source_id='$sale_id'::uuid and source_type in ('sale','sale_void'); delete from public.sales where id='$sale_id'::uuid;" >/dev/null 2>&1 || true
        "${psql_cmd[@]}" --command "delete from public.activity_audit_log where record_id='$sale_id'::uuid;" >/dev/null 2>&1 || true
      done <<< "$sale_ids"
    fi
    "${psql_cmd[@]}" --command "delete from public.products where id='$product_id'::uuid; delete from public.activity_audit_log where record_id='$product_id'::uuid;" >/dev/null 2>&1 || true
  fi
  if [[ "$created_shift" == "true" && -n "$shift_id" ]]; then
    "${psql_cmd[@]}" --command "delete from public.cash_shifts where id='$shift_id'::uuid; delete from public.activity_audit_log where record_id='$shift_id'::uuid;" >/dev/null 2>&1 || true
  fi
  rm -f "$out1" "$out2"
}
trap cleanup EXIT

product_id="$("${psql_cmd[@]}" --command "insert into public.products(workspace_id,name,sku,category,price,cost,stock,is_active) values('$workspace_id'::uuid,'[TEST] Concurrent checkout','$sku','[TEST]',10000,4000,1,true) returning id")"

shift_id="$("${psql_cmd[@]}" --command "select id::text from public.cash_shifts where workspace_id='$workspace_id'::uuid and status='open' limit 1")"
if [[ -z "$shift_id" ]]; then
  shift_id="$("${psql_cmd[@]}" --command "insert into public.cash_shifts(workspace_id,opened_by,opening_cash,status) values('$workspace_id'::uuid,'$user_id'::uuid,0,'open') returning id")"
  created_shift="true"
fi

checkout_sql="select set_config('request.jwt.claim.sub','$user_id',false); select set_config('request.jwt.claims','{\"sub\":\"$user_id\",\"role\":\"authenticated\"}',false); select public.create_pos_sale('$workspace_id'::uuid,jsonb_build_array(jsonb_build_object('product_id','$product_id'::uuid,'quantity',1)),0,'cash',10000,'$shift_id'::uuid);"

"${psql_cmd[@]}" --command "$checkout_sql" >"$out1" 2>&1 &
pid1=$!
"${psql_cmd[@]}" --command "$checkout_sql" >"$out2" 2>&1 &
pid2=$!

set +e
wait "$pid1"; status1=$?
wait "$pid2"; status2=$?
set -e

successes=0
[[ "$status1" -eq 0 ]] && successes=$((successes + 1))
[[ "$status2" -eq 0 ]] && successes=$((successes + 1))
if [[ "$successes" -ne 1 ]]; then
  echo "FAIL: expected exactly one successful checkout; exit statuses were $status1 and $status2."
  cat "$out1" "$out2"
  exit 1
fi

result="$("${psql_cmd[@]}" --command "select (select count(*) from public.sales s join public.sale_items i on i.sale_id=s.id where i.product_id='$product_id'::uuid)::text || '|' || (select stock::text from public.products where id='$product_id'::uuid)")"
IFS='|' read -r sale_count stock_left <<< "$result"
if [[ "$sale_count" != "1" || "$stock_left" != "0" ]]; then
  echo "FAIL: expected one sale and stock 0; got sales=$sale_count stock=$stock_left."
  cat "$out1" "$out2"
  exit 1
fi

echo "PASS: two concurrent checkout sessions competed for stock=1; exactly one sale committed and stock ended at 0."
