-- MODUDECK POS - Migration 006
-- Enforce shift integrity for all new checkouts and cash expenses.
-- Existing historical rows are intentionally preserved.

begin;

-- A checkout must always be attached to an open shift.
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
begin
  if auth.uid() is null then
    raise exception 'Silakan login terlebih dahulu.';
  end if;

  if p_shift_id is null then
    raise exception 'Shift kasir wajib dibuka sebelum membuat transaksi.';
  end if;

  select * into shift_row
  from public.cash_shifts
  where id = p_shift_id
    and workspace_id = p_workspace_id
    and status = 'open'
  for update;

  if not found then
    raise exception 'Shift aktif tidak ditemukan. Muat ulang halaman shift kasir.';
  end if;

  -- The legacy function remains as an internal implementation only.
  result_value := public.create_pos_sale(
    p_workspace_id,
    p_items,
    p_discount,
    p_payment_method,
    p_paid_amount
  );

  sale_id_value := (result_value->>'sale_id')::uuid;
  update public.sales
    set shift_id = p_shift_id
    where id = sale_id_value
      and workspace_id = p_workspace_id;

  if not found then
    raise exception 'Relasi shift gagal disimpan. Transaksi dibatalkan.';
  end if;

  return result_value;
end;
$$;

-- Prevent direct calls to the legacy 5-argument RPC from authenticated clients.
-- The 6-argument SECURITY DEFINER function can still invoke it as its owner.
revoke all on function public.create_pos_sale(uuid,jsonb,numeric,text,numeric)
  from public, anon, authenticated;
grant execute on function public.create_pos_sale(uuid,jsonb,numeric,text,numeric,uuid)
  to authenticated;

-- Validate expense-to-shift relationship at database level, not only in the UI.
create or replace function public.enforce_expense_shift_integrity()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  shift_status text;
  shift_workspace uuid;
begin
  if new.shift_id is null then
    if new.payment_method = 'cash' then
      raise exception 'Pengeluaran tunai wajib terkait dengan shift kasir yang aktif.';
    end if;
    return new;
  end if;

  select status, workspace_id
    into shift_status, shift_workspace
  from public.cash_shifts
  where id = new.shift_id
  for update;

  if not found
    or shift_workspace <> new.workspace_id
    or shift_status <> 'open' then
    raise exception 'Pengeluaran hanya dapat dikaitkan dengan shift aktif pada workspace yang sama.';
  end if;

  return new;
end;
$$;

drop trigger if exists expenses_shift_integrity on public.expenses;
create trigger expenses_shift_integrity
before insert or update of workspace_id, shift_id, payment_method
on public.expenses
for each row execute function public.enforce_expense_shift_integrity();

commit;

-- Verification:
-- 1) Authenticated cannot execute the legacy 5-argument checkout RPC.
-- 2) New 6-argument checkout rejects NULL or closed/wrong-workspace shifts.
-- 3) Cash expenses require an open shift in the same workspace.
-- 4) Existing historical sales/expenses are not rewritten.
