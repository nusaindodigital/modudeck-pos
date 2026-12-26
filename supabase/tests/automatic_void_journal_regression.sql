-- MODUDECK POS: automated, non-destructive void + journal regression test
-- Run in Supabase SQL Editor as the project database owner.
-- All test rows are created inside one transaction and ROLLED BACK at the end.
-- No existing sale, expense, product, stock, shift, or journal is modified.

begin;

do $test$
declare
  v_workspace_id uuid;
  v_user_id uuid;
  v_product_id uuid;
  v_shift_id uuid;
  v_sale_id uuid;
  v_sale_journal_id uuid;
  v_sale_reversal_id uuid;
  v_expense_id uuid;
  v_expense_journal_id uuid;
  v_expense_reversal_id uuid;
  v_cash_expense_id uuid;
  v_result jsonb;
  v_stock_before integer;
  v_stock_after integer;
  v_debit numeric(16,2);
  v_credit numeric(16,2);
  v_count integer;
begin
  -- Use an existing owner/admin identity only to exercise the same authorization
  -- checks as the application. The simulated JWT claim is transaction-local.
  select m.workspace_id, m.user_id
    into v_workspace_id, v_user_id
  from public.memberships m
  where m.role in ('owner','admin')
  order by m.created_at nulls last
  limit 1;

  if v_workspace_id is null or v_user_id is null then
    raise exception 'TEST BLOCKED: tidak ditemukan membership owner/admin.';
  end if;

  perform set_config('request.jwt.claim.sub', v_user_id::text, true);
  perform set_config('request.jwt.claims',
    jsonb_build_object('sub', v_user_id::text, 'role', 'authenticated')::text, true);

  -- Isolated test product and shift; both disappear on ROLLBACK.
  insert into public.products(workspace_id,name,sku,category,price,cost,stock,is_active)
  values(v_workspace_id,'[TEST] Produk void otomatis',
    'AUTO-VOID-'||replace(gen_random_uuid()::text,'-',''),
    'Pengujian',10000,4000,10,true)
  returning id, stock into v_product_id, v_stock_before;

  select id into v_shift_id
  from public.cash_shifts
  where workspace_id=v_workspace_id and status='open'
  limit 1;

  if v_shift_id is null then
    insert into public.cash_shifts(workspace_id,opened_by,opening_cash,status)
    values(v_workspace_id,v_user_id,0,'open')
    returning id into v_shift_id;
  end if;

  -- Create a real checkout through the production RPC: stock decrement and
  -- automatic sale journal must both happen.
  v_result := public.create_pos_sale(
    v_workspace_id,
    jsonb_build_array(jsonb_build_object('product_id',v_product_id,'quantity',1)),
    0,'cash',10000,v_shift_id
  );
  v_sale_id := (v_result->>'sale_id')::uuid;

  select id into v_sale_journal_id
  from public.journal_entries
  where workspace_id=v_workspace_id and source_type='sale' and source_id=v_sale_id;

  if v_sale_journal_id is null then
    raise exception 'FAIL: jurnal penjualan otomatis tidak terbentuk.';
  end if;

  select stock into v_stock_after from public.products where id=v_product_id;
  if v_stock_after <> v_stock_before - 1 then
    raise exception 'FAIL: stok tidak berkurang tepat 1 setelah checkout. Sebelum %, sesudah %.',
      v_stock_before,v_stock_after;
  end if;

  -- Void the sale using the same RPC used by the application.
  perform public.void_pos_sale(v_sale_id,'[TEST] regression test otomatis');

  if (select status from public.sales where id=v_sale_id) <> 'voided' then
    raise exception 'FAIL: status penjualan tidak berubah menjadi voided.';
  end if;

  select stock into v_stock_after from public.products where id=v_product_id;
  if v_stock_after <> v_stock_before then
    raise exception 'FAIL: stok tidak kembali ke nilai awal. Awal %, akhir %.',
      v_stock_before,v_stock_after;
  end if;

  if (select status from public.journal_entries where id=v_sale_journal_id) <> 'reversed' then
    raise exception 'FAIL: jurnal penjualan asli tidak berstatus reversed.';
  end if;

  select id into v_sale_reversal_id
  from public.journal_entries
  where workspace_id=v_workspace_id and source_type='sale_void' and source_id=v_sale_id;

  if v_sale_reversal_id is null then
    raise exception 'FAIL: jurnal pembalik penjualan tidak terbentuk.';
  end if;

  select count(*) into v_count
  from public.journal_entries
  where workspace_id=v_workspace_id and source_type='sale_void' and source_id=v_sale_id;
  if v_count <> 1 then
    raise exception 'FAIL: jumlah jurnal pembalik penjualan bukan tepat satu (%).',v_count;
  end if;

  select coalesce(sum(debit),0),coalesce(sum(credit),0)
    into v_debit,v_credit
  from public.journal_lines where journal_entry_id=v_sale_reversal_id;
  if v_debit <> v_credit then
    raise exception 'FAIL: jurnal pembalik penjualan tidak seimbang. Debit %, kredit %.',v_debit,v_credit;
  end if;

  -- Non-cash expense: insert trigger posts its journal, void RPC must reverse it.
  insert into public.expenses(workspace_id,shift_id,created_by,category,description,amount,payment_method,expense_date)
  values(v_workspace_id,v_shift_id,v_user_id,'Pengujian','[TEST] Pengeluaran transfer otomatis',
    2500,'transfer',(now() at time zone 'Asia/Jakarta')::date)
  returning id into v_expense_id;

  select id into v_expense_journal_id
  from public.journal_entries
  where workspace_id=v_workspace_id and source_type='expense' and source_id=v_expense_id;

  if v_expense_journal_id is null then
    raise exception 'FAIL: jurnal pengeluaran otomatis tidak terbentuk.';
  end if;

  perform public.void_non_cash_expense(v_expense_id,'[TEST] regression test otomatis');

  if (select status from public.expenses where id=v_expense_id) <> 'voided' then
    raise exception 'FAIL: status pengeluaran tidak berubah menjadi voided.';
  end if;
  if (select status from public.journal_entries where id=v_expense_journal_id) <> 'reversed' then
    raise exception 'FAIL: jurnal pengeluaran asli tidak berstatus reversed.';
  end if;

  select id into v_expense_reversal_id
  from public.journal_entries
  where workspace_id=v_workspace_id and source_type='expense_void' and source_id=v_expense_id;

  if v_expense_reversal_id is null then
    raise exception 'FAIL: jurnal pembalik pengeluaran tidak terbentuk.';
  end if;

  select count(*) into v_count
  from public.journal_entries
  where workspace_id=v_workspace_id and source_type='expense_void' and source_id=v_expense_id;
  if v_count <> 1 then
    raise exception 'FAIL: jumlah jurnal pembalik pengeluaran bukan tepat satu (%).',v_count;
  end if;

  select coalesce(sum(debit),0),coalesce(sum(credit),0)
    into v_debit,v_credit
  from public.journal_lines where journal_entry_id=v_expense_reversal_id;
  if v_debit <> v_credit then
    raise exception 'FAIL: jurnal pembalik pengeluaran tidak seimbang. Debit %, kredit %.',v_debit,v_credit;
  end if;

  -- Cash expense must be rejected by the business rule (cash already disbursed).
  insert into public.expenses(workspace_id,shift_id,created_by,category,description,amount,payment_method,expense_date)
  values(v_workspace_id,v_shift_id,v_user_id,'Pengujian','[TEST] Pengeluaran tunai tidak boleh void',
    1000,'cash',(now() at time zone 'Asia/Jakarta')::date)
  returning id into v_cash_expense_id;

  begin
    perform public.void_non_cash_expense(v_cash_expense_id,'[TEST] harus ditolak');
    raise exception 'FAIL: pengeluaran tunai justru berhasil dibatalkan.';
  exception
    when others then
      if sqlerrm = 'FAIL: pengeluaran tunai justru berhasil dibatalkan.' then
        raise;
      end if;
      if position('Pengeluaran tunai tidak dapat dibatalkan langsung' in sqlerrm) = 0 then
        raise exception 'FAIL: pengeluaran tunai ditolak dengan alasan tidak sesuai: %',sqlerrm;
      end if;
  end;

  if (select status from public.expenses where id=v_cash_expense_id) <> 'active' then
    raise exception 'FAIL: pengeluaran tunai berubah status meski pembatalan ditolak.';
  end if;

  raise notice 'PASS: sale checkout/journal, sale void, stock restoration, sale reversal, non-cash expense journal/void/reversal, balanced reversal entries, and cash-expense rejection.';
end
$test$;

-- Intentional: revert every synthetic test row and all trigger effects.
rollback;
