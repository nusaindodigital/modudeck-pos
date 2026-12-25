-- MODUDECK POS - Migration 007
-- Auditable sale voids and non-destructive expense correction.
-- Existing transactions are preserved as active; no historical rows are rewritten.

begin;

alter table public.sales
  add column if not exists status text not null default 'completed'
    check (status in ('completed','voided')),
  add column if not exists voided_at timestamptz,
  add column if not exists voided_by uuid references auth.users(id),
  add column if not exists void_reason text;

alter table public.expenses
  add column if not exists status text not null default 'active'
    check (status in ('active','voided')),
  add column if not exists voided_at timestamptz,
  add column if not exists voided_by uuid references auth.users(id),
  add column if not exists void_reason text;

create table if not exists public.transaction_audit_log (
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references public.workspaces(id) on delete cascade,
  entity_type text not null check (entity_type in ('sale','expense')),
  entity_id uuid not null,
  action text not null check (action in ('void')),
  reason text not null,
  performed_by uuid not null references auth.users(id),
  performed_at timestamptz not null default now(),
  details jsonb not null default '{}'::jsonb
);
create index if not exists transaction_audit_workspace_time_idx
  on public.transaction_audit_log(workspace_id, performed_at desc);
create index if not exists transaction_audit_entity_idx
  on public.transaction_audit_log(entity_type, entity_id, performed_at desc);

alter table public.transaction_audit_log enable row level security;
drop policy if exists "Members can read transaction audit log" on public.transaction_audit_log;
create policy "Members can read transaction audit log" on public.transaction_audit_log
for select to authenticated using (public.is_workspace_member(workspace_id));
grant select on public.transaction_audit_log to authenticated;
revoke insert, update, delete on public.transaction_audit_log from public, anon, authenticated;

-- Only completed sales in an OPEN shift may be voided. Closed shifts are immutable.
create or replace function public.void_pos_sale(
  p_sale_id uuid,
  p_reason text
) returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  sale_row public.sales%rowtype;
  shift_row public.cash_shifts%rowtype;
  item_row record;
begin
  if auth.uid() is null then raise exception 'Silakan login terlebih dahulu.'; end if;
  if nullif(trim(coalesce(p_reason,'')), '') is null then
    raise exception 'Alasan pembatalan wajib diisi.';
  end if;

  select * into sale_row
  from public.sales where id = p_sale_id
  for update;
  if not found then raise exception 'Transaksi tidak ditemukan.'; end if;

  if not exists (
    select 1 from public.memberships m
    where m.workspace_id = sale_row.workspace_id
      and m.user_id = auth.uid()
      and m.role in ('owner','admin')
  ) then
    raise exception 'Hanya owner atau admin yang dapat membatalkan transaksi.';
  end if;

  if sale_row.status <> 'completed' then
    raise exception 'Transaksi sudah dibatalkan atau tidak berstatus aktif.';
  end if;
  if sale_row.shift_id is null then
    raise exception 'Transaksi lama tanpa relasi shift tidak dapat dibatalkan dari menu ini.';
  end if;

  select * into shift_row
  from public.cash_shifts
  where id = sale_row.shift_id and workspace_id = sale_row.workspace_id
  for update;
  if not found or shift_row.status <> 'open' then
    raise exception 'Shift transaksi sudah ditutup. Gunakan prosedur koreksi resmi; shift final tidak diubah.';
  end if;

  -- Restore stock exactly once inside the same transaction.
  for item_row in
    select product_id, sum(quantity)::integer as quantity
    from public.sale_items
    where sale_id = sale_row.id
    group by product_id
    order by product_id
  loop
    update public.products
    set stock = stock + item_row.quantity, updated_at = now()
    where id = item_row.product_id and workspace_id = sale_row.workspace_id;
    if not found then
      raise exception 'Produk pada transaksi tidak ditemukan; pembatalan dibatalkan.';
    end if;
  end loop;

  update public.sales
  set status = 'voided',
      voided_at = now(),
      voided_by = auth.uid(),
      void_reason = trim(p_reason)
  where id = sale_row.id and status = 'completed';

  if not found then raise exception 'Status transaksi berubah. Pembatalan dibatalkan.'; end if;

  insert into public.transaction_audit_log
    (workspace_id, entity_type, entity_id, action, reason, performed_by, details)
  values
    (sale_row.workspace_id, 'sale', sale_row.id, 'void', trim(p_reason), auth.uid(),
     jsonb_build_object('invoice_no', sale_row.invoice_no, 'total', sale_row.total,
                        'payment_method', sale_row.payment_method, 'shift_id', sale_row.shift_id));

  return jsonb_build_object('sale_id', sale_row.id, 'status', 'voided',
                            'invoice_no', sale_row.invoice_no, 'stock_restored', true);
end;
$$;

revoke all on function public.void_pos_sale(uuid,text) from public, anon;
grant execute on function public.void_pos_sale(uuid,text) to authenticated;

-- Do not permit permanent deletion of expense history. Cash expenses are
-- physically disbursed and cannot be "voided" without a cash refund workflow.
drop policy if exists "Owners and admins can delete workspace expenses" on public.expenses;
revoke delete on public.expenses from public, anon, authenticated;

create or replace function public.void_non_cash_expense(
  p_expense_id uuid,
  p_reason text
) returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  expense_row public.expenses%rowtype;
begin
  if auth.uid() is null then raise exception 'Silakan login terlebih dahulu.'; end if;
  if nullif(trim(coalesce(p_reason,'')), '') is null then
    raise exception 'Alasan koreksi wajib diisi.';
  end if;

  select * into expense_row
  from public.expenses where id = p_expense_id
  for update;
  if not found then raise exception 'Pengeluaran tidak ditemukan.'; end if;

  if not exists (
    select 1 from public.memberships m
    where m.workspace_id = expense_row.workspace_id
      and m.user_id = auth.uid()
      and m.role in ('owner','admin')
  ) then
    raise exception 'Hanya owner atau admin yang dapat mengoreksi pengeluaran.';
  end if;
  if expense_row.status <> 'active' then
    raise exception 'Pengeluaran sudah dibatalkan.';
  end if;
  if expense_row.payment_method = 'cash' then
    raise exception 'Pengeluaran tunai tidak dapat dibatalkan langsung karena uang sudah keluar. Catat pengembalian kas sebagai transaksi terpisah.';
  end if;

  update public.expenses
  set status = 'voided', voided_at = now(), voided_by = auth.uid(),
      void_reason = trim(p_reason)
  where id = expense_row.id and status = 'active';
  if not found then raise exception 'Status pengeluaran berubah. Koreksi dibatalkan.'; end if;

  insert into public.transaction_audit_log
    (workspace_id, entity_type, entity_id, action, reason, performed_by, details)
  values
    (expense_row.workspace_id, 'expense', expense_row.id, 'void', trim(p_reason), auth.uid(),
     jsonb_build_object('description', expense_row.description, 'amount', expense_row.amount,
                        'payment_method', expense_row.payment_method));

  return jsonb_build_object('expense_id', expense_row.id, 'status', 'voided');
end;
$$;

revoke all on function public.void_non_cash_expense(uuid,text) from public, anon;
grant execute on function public.void_non_cash_expense(uuid,text) to authenticated;

-- Shift closing and reports must ignore voided sales/expenses.
create or replace function public.close_cash_shift(
  p_shift_id uuid,
  p_counted_cash numeric,
  p_note text default null
) returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  shift_row public.cash_shifts%rowtype;
  expected_value numeric(14,2);
begin
  if auth.uid() is null then raise exception 'Silakan login terlebih dahulu.'; end if;
  if coalesce(p_counted_cash, -1) < 0 then raise exception 'Uang fisik tidak boleh negatif.'; end if;

  select * into shift_row from public.cash_shifts
  where id = p_shift_id and status = 'open' for update;
  if not found then raise exception 'Shift tidak ditemukan atau sudah ditutup.'; end if;
  if not public.is_workspace_member(shift_row.workspace_id) then
    raise exception 'Akun tidak memiliki akses ke shift ini.';
  end if;

  select shift_row.opening_cash
    + coalesce((
      select sum(s.paid_amount - s.change_amount)
      from public.sales s
      where s.workspace_id = shift_row.workspace_id
        and s.payment_method = 'cash'
        and s.status = 'completed'
        and (
          s.shift_id = shift_row.id
          or (
            s.shift_id is null
            and s.created_at >= shift_row.opened_at
            and s.created_at <= now()
          )
        )
    ), 0)
    - coalesce((
      select sum(e.amount)
      from public.expenses e
      where e.shift_id = shift_row.id
        and e.payment_method = 'cash'
        and e.status = 'active'
    ), 0)
  into expected_value;

  update public.cash_shifts
  set status = 'closed', closed_by = auth.uid(), closed_at = now(),
      counted_cash = p_counted_cash, expected_cash = expected_value,
      cash_difference = p_counted_cash - expected_value,
      closing_note = nullif(trim(coalesce(p_note,'')), '')
  where id = p_shift_id;

  return jsonb_build_object('shift_id',p_shift_id,'expected_cash',expected_value,
    'counted_cash',p_counted_cash,'cash_difference',p_counted_cash-expected_value);
end;
$$;

revoke all on function public.close_cash_shift(uuid,numeric,text) from public, anon;
grant execute on function public.close_cash_shift(uuid,numeric,text) to authenticated;

commit;
