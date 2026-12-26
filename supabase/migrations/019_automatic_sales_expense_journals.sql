-- MODUDECK 019: automatic journals for POS sales and operating expenses.
-- The journal is written in the same database transaction as the source operation.
begin;

-- Contra-revenue account for discounts; safe to apply to existing and future workspaces.
insert into public.chart_of_accounts(workspace_id,code,name,account_type,normal_balance,is_system)
select id,'4004','Potongan Penjualan','revenue','debit',true from public.workspaces
on conflict(workspace_id,code) do nothing;

-- Post a completed sale after the atomic checkout routine has inserted every sale item.
create or replace function public.post_sale_journal(p_sale_id uuid)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  sale_row public.sales%rowtype;
  journal_id uuid;
  cash_account uuid;
  revenue_account uuid;
  discount_account uuid;
  cogs_account uuid;
  inventory_account uuid;
  paid_account uuid;
  cogs_value numeric(16,2);
  entry_number text;
begin
  select * into sale_row from public.sales where id = p_sale_id;
  if not found then raise exception 'Transaksi penjualan tidak ditemukan.'; end if;
  if sale_row.status <> 'completed' then
    raise exception 'Hanya penjualan aktif yang dapat dijurnal.';
  end if;

  select id into cash_account from public.chart_of_accounts
    where workspace_id=sale_row.workspace_id and code=case when sale_row.payment_method='cash' then '1001' else '1002' end and is_active;
  select id into revenue_account from public.chart_of_accounts
    where workspace_id=sale_row.workspace_id and code='4001' and is_active;
  select id into discount_account from public.chart_of_accounts
    where workspace_id=sale_row.workspace_id and code='4004' and is_active;
  select id into cogs_account from public.chart_of_accounts
    where workspace_id=sale_row.workspace_id and code='5001' and is_active;
  select id into inventory_account from public.chart_of_accounts
    where workspace_id=sale_row.workspace_id and code='1004' and is_active;

  if cash_account is null or revenue_account is null or cogs_account is null or inventory_account is null then
    raise exception 'Akun standar akuntansi belum lengkap. Periksa COA workspace.';
  end if;
  if sale_row.discount > 0 and discount_account is null then
    raise exception 'Akun potongan penjualan 4004 belum tersedia.';
  end if;

  if exists(select 1 from public.journal_entries where workspace_id=sale_row.workspace_id and source_type='sale' and source_id=sale_row.id) then
    select id into journal_id from public.journal_entries where workspace_id=sale_row.workspace_id and source_type='sale' and source_id=sale_row.id;
    return journal_id;
  end if;

  select coalesce(sum(unit_cost * quantity),0) into cogs_value
    from public.sale_items where sale_id=sale_row.id;

  entry_number := 'JU-' || to_char(sale_row.created_at at time zone 'Asia/Jakarta','YYMMDD') || '-' || upper(substr(replace(gen_random_uuid()::text,'-',''),1,6));
  insert into public.journal_entries(workspace_id,entry_no,entry_date,description,source_type,source_id,status,created_by,posted_at)
  values(sale_row.workspace_id,entry_number,(sale_row.created_at at time zone 'Asia/Jakarta')::date,
    'Penjualan '||sale_row.invoice_no,'sale',sale_row.id,'posted',sale_row.created_by,now())
  returning id into journal_id;

  -- Net proceeds debit; gross sales credit; discount is contra-revenue debit.
  insert into public.journal_lines(workspace_id,journal_entry_id,account_id,description,debit,credit)
  values(sale_row.workspace_id,journal_id,cash_account,'Penerimaan penjualan '||sale_row.invoice_no,sale_row.total,0);
  if sale_row.discount > 0 then
    insert into public.journal_lines(workspace_id,journal_entry_id,account_id,description,debit,credit)
    values(sale_row.workspace_id,journal_id,discount_account,'Potongan penjualan '||sale_row.invoice_no,sale_row.discount,0);
  end if;
  insert into public.journal_lines(workspace_id,journal_entry_id,account_id,description,debit,credit)
  values(sale_row.workspace_id,journal_id,revenue_account,'Pendapatan penjualan '||sale_row.invoice_no,0,sale_row.subtotal);

  if cogs_value > 0 then
    insert into public.journal_lines(workspace_id,journal_entry_id,account_id,description,debit,credit)
    values
      (sale_row.workspace_id,journal_id,cogs_account,'HPP penjualan '||sale_row.invoice_no,cogs_value,0),
      (sale_row.workspace_id,journal_id,inventory_account,'Pengurangan persediaan '||sale_row.invoice_no,0,cogs_value);
  end if;

  return journal_id;
end;
$$;

revoke all on function public.post_sale_journal(uuid) from public, anon, authenticated;

-- Operating expenses use the cash or bank account and a default operating-expense account.
create or replace function public.post_expense_journal(p_expense_id uuid)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  expense_row public.expenses%rowtype;
  journal_id uuid;
  debit_account uuid;
  credit_account uuid;
  entry_number text;
begin
  select * into expense_row from public.expenses where id=p_expense_id;
  if not found then raise exception 'Pengeluaran tidak ditemukan.'; end if;
  if expense_row.status <> 'active' then raise exception 'Hanya pengeluaran aktif yang dapat dijurnal.'; end if;

  select id into debit_account from public.chart_of_accounts
    where workspace_id=expense_row.workspace_id and code='5002' and is_active;
  select id into credit_account from public.chart_of_accounts
    where workspace_id=expense_row.workspace_id
      and code=case when expense_row.payment_method='cash' then '1001' else '1002' end and is_active;
  if debit_account is null or credit_account is null then
    raise exception 'Akun beban operasional atau kas/bank belum tersedia.';
  end if;

  if exists(select 1 from public.journal_entries where workspace_id=expense_row.workspace_id and source_type='expense' and source_id=expense_row.id) then
    select id into journal_id from public.journal_entries where workspace_id=expense_row.workspace_id and source_type='expense' and source_id=expense_row.id;
    return journal_id;
  end if;

  entry_number := 'JU-' || to_char(expense_row.expense_date,'YYMMDD') || '-' || upper(substr(replace(gen_random_uuid()::text,'-',''),1,6));
  insert into public.journal_entries(workspace_id,entry_no,entry_date,description,source_type,source_id,status,created_by,posted_at)
  values(expense_row.workspace_id,entry_number,expense_row.expense_date,
    'Pengeluaran: '||expense_row.description,'expense',expense_row.id,'posted',expense_row.created_by,now())
  returning id into journal_id;

  insert into public.journal_lines(workspace_id,journal_entry_id,account_id,description,debit,credit)
  values
    (expense_row.workspace_id,journal_id,debit_account,expense_row.category||': '||expense_row.description,expense_row.amount,0),
    (expense_row.workspace_id,journal_id,credit_account,'Pembayaran pengeluaran '||expense_row.description,0,expense_row.amount);
  return journal_id;
end;
$$;

revoke all on function public.post_expense_journal(uuid) from public, anon, authenticated;

-- Reversal journals preserve the original posted entry and record the void/correction separately.
create or replace function public.reverse_source_journal()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  original_entry public.journal_entries%rowtype;
  reversal_id uuid;
  reversal_no text;
begin
  if old.status='completed' and new.status='voided' and tg_table_name='sales' then
    select * into original_entry from public.journal_entries
      where workspace_id=new.workspace_id and source_type='sale' and source_id=new.id and status='posted';
  elsif old.status='active' and new.status='voided' and tg_table_name='expenses' then
    select * into original_entry from public.journal_entries
      where workspace_id=new.workspace_id and source_type='expense' and source_id=new.id and status='posted';
  else
    return new;
  end if;

  if not found then return new; end if;

  if exists(select 1 from public.journal_entries where workspace_id=new.workspace_id
    and source_type=case when tg_table_name='sales' then 'sale_void' else 'expense_void' end
    and source_id=new.id) then return new; end if;

  reversal_no := 'JU-BALIK-' || to_char(now() at time zone 'Asia/Jakarta','YYMMDD') || '-' || upper(substr(replace(gen_random_uuid()::text,'-',''),1,6));
  insert into public.journal_entries(workspace_id,entry_no,entry_date,description,source_type,source_id,status,created_by,posted_at)
  values(new.workspace_id,reversal_no,(now() at time zone 'Asia/Jakarta')::date,
    'Pembalikan jurnal '||original_entry.entry_no,
    case when tg_table_name='sales' then 'sale_void' else 'expense_void' end,
    new.id,'posted',auth.uid(),now())
  returning id into reversal_id;

  insert into public.journal_lines(workspace_id,journal_entry_id,account_id,description,debit,credit)
  select workspace_id,reversal_id,account_id,'Pembalikan: '||coalesce(description,''),
    credit,debit
  from public.journal_lines where journal_entry_id=original_entry.id and workspace_id=new.workspace_id;

  update public.journal_entries set status='reversed' where id=original_entry.id;
  return new;
end;
$$;

drop trigger if exists sales_auto_journal_void on public.sales;
create trigger sales_auto_journal_void
after update of status on public.sales
for each row execute function public.reverse_source_journal();

drop trigger if exists expenses_auto_journal_void on public.expenses;
create trigger expenses_auto_journal_void
after update of status on public.expenses
for each row execute function public.reverse_source_journal();

-- Replace the six-argument checkout wrapper to post a journal only after all sale items exist.
create or replace function public.create_pos_sale(
  p_workspace_id uuid,
  p_items jsonb,
  p_discount numeric,
  p_payment_method text,
  p_paid_amount numeric,
  p_shift_id uuid
) returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  shift_row public.cash_shifts%rowtype;
  result_value jsonb;
  sale_id_value uuid;
  journal_id uuid;
begin
  if auth.uid() is null then raise exception 'Silakan login terlebih dahulu.'; end if;
  if p_shift_id is null then raise exception 'Shift kasir wajib dibuka sebelum membuat transaksi.'; end if;

  select * into shift_row from public.cash_shifts
    where id=p_shift_id and workspace_id=p_workspace_id and status='open'
    for update;
  if not found then raise exception 'Shift aktif tidak ditemukan. Muat ulang halaman shift kasir.'; end if;

  result_value := public.create_pos_sale(p_workspace_id,p_items,p_discount,p_payment_method,p_paid_amount);
  sale_id_value := (result_value->>'sale_id')::uuid;

  update public.sales set shift_id=p_shift_id
    where id=sale_id_value and workspace_id=p_workspace_id;
  if not found then raise exception 'Relasi shift gagal disimpan. Transaksi dibatalkan.'; end if;

  journal_id := public.post_sale_journal(sale_id_value);
  return result_value || jsonb_build_object('journal_id',journal_id);
end;
$$;

revoke all on function public.create_pos_sale(uuid,jsonb,numeric,text,numeric,uuid) from public, anon;
grant execute on function public.create_pos_sale(uuid,jsonb,numeric,text,numeric,uuid) to authenticated;

-- A new expense and its journal either both commit or both roll back.
create or replace function public.expenses_auto_journal_insert()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform public.post_expense_journal(new.id);
  return new;
end;
$$;

drop trigger if exists expenses_auto_journal_insert on public.expenses;
create trigger expenses_auto_journal_insert
after insert on public.expenses
for each row execute function public.expenses_auto_journal_insert();

-- Backfill existing active transactions without touching their source records.
do $$
declare row_record record;
begin
  for row_record in select id from public.sales where status='completed' loop
    perform public.post_sale_journal(row_record.id);
  end loop;
  for row_record in select id from public.expenses where status='active' loop
    perform public.post_expense_journal(row_record.id);
  end loop;
end;
$$;

commit;
