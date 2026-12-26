-- MODUDECK POS: closed-shift correction + journal reversal regression.
-- Synthetic fixture only. All inserted rows and trigger effects are rolled back.
-- Run ONLY against a dedicated staging/test database, never production.

begin;

do $test$
declare
  v_workspace_id uuid;
  v_user_id uuid;
  v_product_id uuid;
  v_shift_id uuid;
  v_sale_id uuid;
  v_source_journal_id uuid;
  v_reversal_journal_id uuid;
  v_stock_before integer;
  v_stock_after integer;
  v_result jsonb;
  v_snapshot_before jsonb;
  v_snapshot_after jsonb;
  v_audit_count integer;
  v_reversal_count integer;
  v_debit numeric(16,2);
  v_credit numeric(16,2);
begin
  select m.workspace_id,m.user_id
    into v_workspace_id,v_user_id
  from public.memberships m
  where m.role in ('owner','admin')
  order by m.created_at nulls last
  limit 1;

  if v_workspace_id is null or v_user_id is null then
    raise exception 'TEST BLOCKED: owner/admin membership tidak ditemukan.';
  end if;

  perform set_config('request.jwt.claim.sub',v_user_id::text,true);
  perform set_config('request.jwt.claims',
    jsonb_build_object('sub',v_user_id::text,'role','authenticated')::text,true);

  insert into public.products(workspace_id,name,sku,category,price,cost,stock,is_active)
  values(v_workspace_id,'[TEST] Produk koreksi shift tertutup',
    'CLOSED-CORRECTION-'||replace(gen_random_uuid()::text,'-',''),
    'Pengujian',10000,4000,5,true)
  returning id,stock into v_product_id,v_stock_before;

  select id into v_shift_id
  from public.cash_shifts
  where workspace_id=v_workspace_id and status='open'
  limit 1;

  if v_shift_id is null then
    insert into public.cash_shifts(workspace_id,opened_by,opening_cash,status)
    values(v_workspace_id,v_user_id,0,'open')
    returning id into v_shift_id;
  end if;

  v_result := public.create_pos_sale(
    v_workspace_id,
    jsonb_build_array(jsonb_build_object('product_id',v_product_id,'quantity',1)),
    0,'cash',10000,v_shift_id
  );
  v_sale_id := (v_result->>'sale_id')::uuid;

  select id into v_source_journal_id
  from public.journal_entries
  where workspace_id=v_workspace_id and source_type='sale' and source_id=v_sale_id
    and status='posted';

  if v_source_journal_id is null then
    raise exception 'FAIL: jurnal sumber penjualan tidak terbentuk sebelum koreksi.';
  end if;

  select stock into v_stock_after from public.products where id=v_product_id;
  if v_stock_after <> v_stock_before-1 then
    raise exception 'FAIL: stok tidak berkurang saat checkout.';
  end if;

  -- Cash sale is 10,000; close shift with the exact expected cash.
  perform public.close_cash_shift(v_shift_id,10000,'[TEST] tutup shift untuk koreksi');

  select jsonb_build_object(
    'status',status,'opening_cash',opening_cash,'expected_cash',expected_cash,
    'counted_cash',counted_cash,'cash_difference',cash_difference,
    'closed_at',closed_at,'closed_by',closed_by
  ) into v_snapshot_before
  from public.cash_shifts where id=v_shift_id;

  v_result := public.correct_closed_shift_sale(
    v_sale_id,'[TEST] koreksi formal shift tertutup',true
  );

  if (v_result->>'status') <> 'voided'
     or (v_result->>'closed_shift_snapshot_changed')::boolean is distinct from false then
    raise exception 'FAIL: RPC tidak mengembalikan status/snapshot yang diharapkan: %',v_result;
  end if;

  if (select status from public.sales where id=v_sale_id) <> 'voided' then
    raise exception 'FAIL: status penjualan tidak menjadi voided.';
  end if;

  select stock into v_stock_after from public.products where id=v_product_id;
  if v_stock_after <> v_stock_before then
    raise exception 'FAIL: stok tidak dipulihkan tepat satu kali. Awal %, akhir %.',
      v_stock_before,v_stock_after;
  end if;

  if (select status from public.journal_entries where id=v_source_journal_id) <> 'reversed' then
    raise exception 'FAIL: jurnal sumber tidak berubah menjadi reversed.';
  end if;

  select count(*) into v_reversal_count
  from public.journal_entries
  where workspace_id=v_workspace_id and source_type='sale_void'
    and source_id=v_sale_id and status='posted';
  select id into v_reversal_journal_id
  from public.journal_entries
  where workspace_id=v_workspace_id and source_type='sale_void'
    and source_id=v_sale_id and status='posted'
  limit 1;

  if v_reversal_count <> 1 or v_reversal_journal_id is null then
    raise exception 'FAIL: harus ada tepat satu jurnal pembalik posted; ditemukan %.',v_reversal_count;
  end if;

  select coalesce(sum(debit),0),coalesce(sum(credit),0)
    into v_debit,v_credit
  from public.journal_lines where journal_entry_id=v_reversal_journal_id;

  if v_debit <> v_credit then
    raise exception 'FAIL: jurnal pembalik tidak seimbang. Debit %, kredit %.',v_debit,v_credit;
  end if;

  -- Ensure the reversal is an exact account-level inverse of the source.
  if exists (
    select 1
    from (
      select
        coalesce(src.account_id,rev.account_id) as account_id,
        coalesce(src.credit_total,0) as expected_debit,
        coalesce(src.debit_total,0) as expected_credit,
        coalesce(rev.debit_total,0) as actual_debit,
        coalesce(rev.credit_total,0) as actual_credit
      from (
        select account_id,sum(debit) debit_total,sum(credit) credit_total
        from public.journal_lines where journal_entry_id=v_source_journal_id group by account_id
      ) src
      full join (
        select account_id,sum(debit) debit_total,sum(credit) credit_total
        from public.journal_lines where journal_entry_id=v_reversal_journal_id group by account_id
      ) rev using(account_id)
    ) q
    where q.expected_debit<>q.actual_debit or q.expected_credit<>q.actual_credit
  ) then
    raise exception 'FAIL: jurnal pembalik tidak membalik nilai per akun secara persis.';
  end if;

  select jsonb_build_object(
    'status',status,'opening_cash',opening_cash,'expected_cash',expected_cash,
    'counted_cash',counted_cash,'cash_difference',cash_difference,
    'closed_at',closed_at,'closed_by',closed_by
  ) into v_snapshot_after
  from public.cash_shifts where id=v_shift_id;

  if v_snapshot_after is distinct from v_snapshot_before then
    raise exception 'FAIL: snapshot shift tertutup berubah. Sebelum %, sesudah %.',
      v_snapshot_before,v_snapshot_after;
  end if;

  select count(*) into v_audit_count
  from public.transaction_audit_log
  where workspace_id=v_workspace_id and entity_type='sale'
    and entity_id=v_sale_id and action='void'
    and details->>'correction_type'='closed_shift_formal_correction';

  if v_audit_count <> 1 then
    raise exception 'FAIL: audit log koreksi formal harus tepat satu; ditemukan %.',v_audit_count;
  end if;

  -- A second correction must fail and must not restore stock a second time.
  begin
    perform public.correct_closed_shift_sale(
      v_sale_id,'[TEST] percobaan koreksi kedua',true
    );
    raise exception 'TEST_EXPECTED_REJECTION: koreksi kedua justru berhasil.';
  exception
    when others then
      if sqlerrm='TEST_EXPECTED_REJECTION: koreksi kedua justru berhasil.' then
        raise;
      end if;
      if position('Transaksi sudah dikoreksi atau tidak berstatus aktif' in sqlerrm)=0 then
        raise exception 'FAIL: koreksi kedua ditolak dengan alasan tidak sesuai: %',sqlerrm;
      end if;
  end;

  select stock into v_stock_after from public.products where id=v_product_id;
  if v_stock_after <> v_stock_before then
    raise exception 'FAIL: percobaan koreksi kedua mengubah stok.';
  end if;

  raise notice 'PASS: closed-shift correction, one-time stock restoration, source journal reversal, exact account-level reversal, immutable shift snapshot, audit log, and duplicate-correction rejection.';
end
$test$;

rollback;
