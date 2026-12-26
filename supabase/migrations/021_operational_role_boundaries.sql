-- MODUDECK POS 021: enforce operational role boundaries in PostgreSQL.
-- Owner/Admin/Cashier may operate shifts and record expenses.
-- Warehouse remains read-only for these financial/cash operations.
-- Product writes and membership management retain their existing Owner/Admin guards.
begin;

drop policy if exists "Members can open workspace shifts" on public.cash_shifts;
drop policy if exists "Authorized operators can open workspace shifts" on public.cash_shifts;
create policy "Authorized operators can open workspace shifts"
  on public.cash_shifts
  for insert to authenticated
  with check (
    opened_by = auth.uid()
    and exists (
      select 1 from public.memberships m
      where m.workspace_id = cash_shifts.workspace_id
        and m.user_id = auth.uid()
        and m.role in ('owner','admin','cashier')
    )
  );

drop policy if exists "Members can add workspace expenses" on public.expenses;
drop policy if exists "Authorized operators can add workspace expenses" on public.expenses;
create policy "Authorized operators can add workspace expenses"
  on public.expenses
  for insert to authenticated
  with check (
    created_by = auth.uid()
    and exists (
      select 1 from public.memberships m
      where m.workspace_id = expenses.workspace_id
        and m.user_id = auth.uid()
        and m.role in ('owner','admin','cashier')
    )
  );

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
  actor_role text;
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

  select m.role into actor_role
  from public.memberships m
  where m.workspace_id = shift_row.workspace_id
    and m.user_id = auth.uid();

  if actor_role is null or actor_role not in ('owner','admin','cashier') then
    raise exception 'Hanya Owner, Admin, atau Kasir yang dapat menutup shift.';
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

revoke all on function public.close_cash_shift(uuid,numeric,text) from public, anon;
grant execute on function public.close_cash_shift(uuid,numeric,text) to authenticated;

commit;
