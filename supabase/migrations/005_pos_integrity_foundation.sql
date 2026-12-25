-- MODUDECK Lontar Sewu - Migration 005
-- POS shift linkage with backward-compatible checkout and shift closing.
-- Apply only after confirming the manual backup is safely stored.

begin;

-- Existing sales are preserved and remain NULL; no historical shift is guessed.
alter table public.sales
  add column if not exists shift_id uuid;

do $$
begin
  if not exists (
    select 1 from pg_constraint
    where conrelid = 'public.sales'::regclass
      and conname = 'sales_shift_id_fkey'
  ) then
    alter table public.sales
      add constraint sales_shift_id_fkey
      foreign key (shift_id)
      references public.cash_shifts(id)
      on delete set null;
  end if;
end $$;

create index if not exists sales_workspace_shift_created_idx
  on public.sales (workspace_id, shift_id, created_at desc)
  where shift_id is not null;

-- Backward-compatible six-argument checkout entry point.
-- The original five-argument function remains available to older clients.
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

  if p_shift_id is not null then
    select * into shift_row
    from public.cash_shifts
    where id = p_shift_id
      and workspace_id = p_workspace_id
      and status = 'open'
    for update;

    if not found then
      raise exception 'Shift aktif tidak ditemukan. Muat ulang halaman shift kasir.';
    end if;
  end if;

  -- Reuse the proven atomic checkout implementation for stock locks,
  -- validation, sale creation, sale items, and stock decrement.
  result_value := public.create_pos_sale(
    p_workspace_id,
    p_items,
    p_discount,
    p_payment_method,
    p_paid_amount
  );

  if p_shift_id is not null then
    sale_id_value := (result_value->>'sale_id')::uuid;
    update public.sales
      set shift_id = p_shift_id
      where id = sale_id_value
        and workspace_id = p_workspace_id;

    if not found then
      raise exception 'Transaksi berhasil dibuat tetapi relasi shift gagal disimpan.';
    end if;
  end if;

  return result_value;
end;
$$;

revoke all on function public.create_pos_sale(uuid,jsonb,numeric,text,numeric,uuid) from public;
revoke all on function public.create_pos_sale(uuid,jsonb,numeric,text,numeric,uuid) from anon;
grant execute on function public.create_pos_sale(uuid,jsonb,numeric,text,numeric,uuid) to authenticated;

-- Close shift using exact shift-linked sales. Legacy rows (NULL shift_id)
-- retain the original time-window fallback so old app versions/data still work.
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
  if auth.uid() is null then
    raise exception 'Silakan login terlebih dahulu.';
  end if;
  if coalesce(p_counted_cash, -1) < 0 then
    raise exception 'Uang fisik tidak boleh negatif.';
  end if;

  select * into shift_row
  from public.cash_shifts
  where id = p_shift_id and status = 'open'
  for update;

  if not found then
    raise exception 'Shift tidak ditemukan atau sudah ditutup.';
  end if;
  if not public.is_workspace_member(shift_row.workspace_id) then
    raise exception 'Akun tidak memiliki akses ke shift ini.';
  end if;

  select shift_row.opening_cash
    + coalesce((
      select sum(s.paid_amount - s.change_amount)
      from public.sales s
      where s.workspace_id = shift_row.workspace_id
        and s.payment_method = 'cash'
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
    ), 0)
  into expected_value;

  update public.cash_shifts
  set status = 'closed',
      closed_by = auth.uid(),
      closed_at = now(),
      counted_cash = p_counted_cash,
      expected_cash = expected_value,
      cash_difference = p_counted_cash - expected_value,
      closing_note = nullif(trim(coalesce(p_note, '')), '')
  where id = p_shift_id;

  return jsonb_build_object(
    'shift_id', p_shift_id,
    'expected_cash', expected_value,
    'counted_cash', p_counted_cash,
    'cash_difference', p_counted_cash - expected_value
  );
end;
$$;

revoke all on function public.close_cash_shift(uuid,numeric,text) from public;
revoke all on function public.close_cash_shift(uuid,numeric,text) from anon;
grant execute on function public.close_cash_shift(uuid,numeric,text) to authenticated;

commit;

-- Verification after applying:
-- 1) sales.shift_id exists and is nullable.
-- 2) sales_shift_id_fkey and sales_workspace_shift_created_idx exist.
-- 3) create_pos_sale has both 5-arg (legacy) and 6-arg (new) signatures.
-- 4) close_cash_shift remains executable by authenticated.
--
-- Do not drop the old 5-argument create_pos_sale function: it keeps deployed
-- older frontend clients working during the transition.
