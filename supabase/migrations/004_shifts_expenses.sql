-- MODUDECK POS V2: cashier shifts and store expenses
-- Run once in Supabase SQL Editor after 003_sales_checkout.sql.

create table if not exists public.cash_shifts (
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references public.workspaces(id) on delete cascade,
  opened_by uuid not null references auth.users(id),
  opened_at timestamptz not null default now(),
  opening_cash numeric(14,2) not null default 0 check (opening_cash >= 0),
  closed_by uuid references auth.users(id),
  closed_at timestamptz,
  counted_cash numeric(14,2),
  expected_cash numeric(14,2),
  cash_difference numeric(14,2),
  status text not null default 'open' check (status in ('open','closed')),
  closing_note text,
  created_at timestamptz not null default now(),
  check ((status = 'open' and closed_at is null) or (status = 'closed' and closed_at is not null))
);
create unique index if not exists cash_shifts_one_open_per_workspace
  on public.cash_shifts(workspace_id) where status = 'open';
create index if not exists cash_shifts_workspace_opened_idx
  on public.cash_shifts(workspace_id, opened_at desc);

create table if not exists public.expenses (
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references public.workspaces(id) on delete cascade,
  shift_id uuid references public.cash_shifts(id) on delete set null,
  created_by uuid not null references auth.users(id),
  category text not null,
  description text not null,
  amount numeric(14,2) not null check (amount > 0),
  payment_method text not null default 'cash' check (payment_method in ('cash','qris','transfer','debit')),
  expense_date date not null default (now() at time zone 'Asia/Jakarta')::date,
  created_at timestamptz not null default now()
);
create index if not exists expenses_workspace_date_idx on public.expenses(workspace_id, expense_date desc);

alter table public.cash_shifts enable row level security;
alter table public.expenses enable row level security;

drop policy if exists "Members can read workspace shifts" on public.cash_shifts;
create policy "Members can read workspace shifts" on public.cash_shifts
for select to authenticated using (public.is_workspace_member(workspace_id));
drop policy if exists "Members can open workspace shifts" on public.cash_shifts;
create policy "Members can open workspace shifts" on public.cash_shifts
for insert to authenticated with check (
  opened_by = auth.uid() and public.is_workspace_member(workspace_id)
);
drop policy if exists "Members can close workspace shifts" on public.cash_shifts;
create policy "Members can close workspace shifts" on public.cash_shifts
for update to authenticated using (public.is_workspace_member(workspace_id))
with check (public.is_workspace_member(workspace_id) and closed_by = auth.uid());

drop policy if exists "Members can read workspace expenses" on public.expenses;
create policy "Members can read workspace expenses" on public.expenses
for select to authenticated using (public.is_workspace_member(workspace_id));
drop policy if exists "Members can add workspace expenses" on public.expenses;
create policy "Members can add workspace expenses" on public.expenses
for insert to authenticated with check (
  created_by = auth.uid() and public.is_workspace_member(workspace_id)
);
drop policy if exists "Owners and admins can delete workspace expenses" on public.expenses;
create policy "Owners and admins can delete workspace expenses" on public.expenses
for delete to authenticated using (
  exists (select 1 from public.memberships m
    where m.workspace_id = expenses.workspace_id and m.user_id = auth.uid()
      and m.role in ('owner','admin'))
);

grant select, insert, update on public.cash_shifts to authenticated;
grant select, insert, delete on public.expenses to authenticated;

-- Expected cash = opening float + cash received by sales - cash change - cash expenses.
create or replace function public.close_cash_shift(p_shift_id uuid, p_counted_cash numeric, p_note text default null)
returns jsonb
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
    where id = p_shift_id and status = 'open'
    for update;
  if not found then raise exception 'Shift tidak ditemukan atau sudah ditutup.'; end if;
  if not public.is_workspace_member(shift_row.workspace_id) then
    raise exception 'Akun tidak memiliki akses ke shift ini.';
  end if;

  select shift_row.opening_cash
    + coalesce((select sum(s.paid_amount - s.change_amount) from public.sales s
      where s.workspace_id = shift_row.workspace_id and s.payment_method = 'cash'
        and s.created_at >= shift_row.opened_at and s.created_at <= now()), 0)
    - coalesce((select sum(e.amount) from public.expenses e
      where e.shift_id = shift_row.id and e.payment_method = 'cash'), 0)
    into expected_value;

  update public.cash_shifts set
    status = 'closed', closed_by = auth.uid(), closed_at = now(),
    counted_cash = p_counted_cash, expected_cash = expected_value,
    cash_difference = p_counted_cash - expected_value,
    closing_note = nullif(trim(coalesce(p_note,'')), '')
  where id = p_shift_id;

  return jsonb_build_object('shift_id',p_shift_id,'expected_cash',expected_value,
    'counted_cash',p_counted_cash,'cash_difference',p_counted_cash-expected_value);
end;
$$;
revoke all on function public.close_cash_shift(uuid,numeric,text) from public;
grant execute on function public.close_cash_shift(uuid,numeric,text) to authenticated;
