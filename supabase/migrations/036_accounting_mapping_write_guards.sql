-- MODUDECK POS 036: enforce accounting mapping account types at the database boundary.
-- This protects writes made through the UI, REST API, SQL and future integrations.
begin;

create or replace function public.guard_accounting_payment_mapping()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_account_type text;
  v_active boolean;
begin
  select account_type,is_active into v_account_type,v_active
  from public.chart_of_accounts
  where id=new.account_id and workspace_id=new.workspace_id;

  if not found or v_account_type <> 'asset' or not v_active then
    raise exception 'Pemetaan pembayaran harus menggunakan akun aset aktif pada workspace yang sama.';
  end if;

  new.updated_at := now();
  return new;
end;
$$;

create or replace function public.guard_accounting_expense_mapping()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_account_type text;
  v_active boolean;
begin
  new.category_key := lower(trim(new.category_key));

  if length(new.category_key) not between 1 and 120 then
    raise exception 'Kategori pengeluaran harus berisi 1 sampai 120 karakter.';
  end if;

  select account_type,is_active into v_account_type,v_active
  from public.chart_of_accounts
  where id=new.account_id and workspace_id=new.workspace_id;

  if not found or v_account_type <> 'expense' or not v_active then
    raise exception 'Pemetaan pengeluaran harus menggunakan akun beban aktif pada workspace yang sama.';
  end if;

  new.updated_at := now();
  return new;
end;
$$;

drop trigger if exists accounting_payment_mapping_guard on public.accounting_payment_mappings;
create trigger accounting_payment_mapping_guard
before insert or update on public.accounting_payment_mappings
for each row execute function public.guard_accounting_payment_mapping();

drop trigger if exists accounting_expense_mapping_guard on public.accounting_expense_mappings;
create trigger accounting_expense_mapping_guard
before insert or update on public.accounting_expense_mappings
for each row execute function public.guard_accounting_expense_mapping();

revoke all on function public.guard_accounting_payment_mapping() from public,anon,authenticated;
revoke all on function public.guard_accounting_expense_mapping() from public,anon,authenticated;

commit;
