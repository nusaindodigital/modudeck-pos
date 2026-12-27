-- MODUDECK POS 023: configurable account mapping for payment methods and expense categories.
-- Additive only: existing posted journals are preserved and never rewritten.
begin;

create table if not exists public.accounting_payment_mappings (
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references public.workspaces(id) on delete cascade,
  payment_method text not null check (payment_method in ('cash','qris','transfer','debit')),
  account_id uuid not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (workspace_id, payment_method),
  foreign key (account_id, workspace_id)
    references public.chart_of_accounts(id, workspace_id)
);

create table if not exists public.accounting_expense_mappings (
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references public.workspaces(id) on delete cascade,
  category_key text not null check (length(category_key) between 1 and 120),
  account_id uuid not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (workspace_id, category_key),
  foreign key (account_id, workspace_id)
    references public.chart_of_accounts(id, workspace_id)
);

create index if not exists accounting_payment_mappings_workspace_idx
  on public.accounting_payment_mappings(workspace_id);
create index if not exists accounting_expense_mappings_workspace_idx
  on public.accounting_expense_mappings(workspace_id);

alter table public.accounting_payment_mappings enable row level security;
alter table public.accounting_expense_mappings enable row level security;

drop policy if exists "Members can read payment account mappings" on public.accounting_payment_mappings;
create policy "Members can read payment account mappings"
  on public.accounting_payment_mappings for select to authenticated
  using (public.is_workspace_member(workspace_id));
drop policy if exists "Workspace admins manage payment account mappings" on public.accounting_payment_mappings;
create policy "Workspace admins manage payment account mappings"
  on public.accounting_payment_mappings for all to authenticated
  using (public.is_workspace_admin(workspace_id))
  with check (public.is_workspace_admin(workspace_id));

drop policy if exists "Members can read expense account mappings" on public.accounting_expense_mappings;
create policy "Members can read expense account mappings"
  on public.accounting_expense_mappings for select to authenticated
  using (public.is_workspace_member(workspace_id));
drop policy if exists "Workspace admins manage expense account mappings" on public.accounting_expense_mappings;
create policy "Workspace admins manage expense account mappings"
  on public.accounting_expense_mappings for all to authenticated
  using (public.is_workspace_admin(workspace_id))
  with check (public.is_workspace_admin(workspace_id));

grant select on public.accounting_payment_mappings, public.accounting_expense_mappings to authenticated;
grant insert, update, delete on public.accounting_payment_mappings, public.accounting_expense_mappings to authenticated;

-- Seed safe defaults. Non-cash methods initially use the existing Bank account;
-- owners/admins can later point each method to a dedicated clearing account.
insert into public.accounting_payment_mappings(workspace_id,payment_method,account_id)
select w.id, pm.payment_method, coa.id
from public.workspaces w
cross join (values ('cash','1001'),('qris','1002'),('transfer','1002'),('debit','1002')) as pm(payment_method,account_code)
join public.chart_of_accounts coa
  on coa.workspace_id=w.id and coa.code=pm.account_code and coa.account_type='asset' and coa.is_active
on conflict (workspace_id,payment_method) do nothing;

-- Preserve categories already used by the workspace and map them to the default expense account.
insert into public.accounting_expense_mappings(workspace_id,category_key,account_id)
select distinct e.workspace_id, lower(trim(e.category)), coa.id
from public.expenses e
join public.chart_of_accounts coa
  on coa.workspace_id=e.workspace_id and coa.code='5002'
where length(trim(e.category)) between 1 and 120 and coa.is_active
on conflict (workspace_id,category_key) do nothing;

-- New workspaces receive payment mappings after the existing COA seed trigger runs.
create or replace function public.seed_workspace_accounting_mappings()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.accounting_payment_mappings(workspace_id,payment_method,account_id)
  select new.id, pm.payment_method, coa.id
  from (values ('cash','1001'),('qris','1002'),('transfer','1002'),('debit','1002')) as pm(payment_method,account_code)
  join public.chart_of_accounts coa
    on coa.workspace_id=new.id and coa.code=pm.account_code
    and coa.account_type='asset' and coa.is_active
  on conflict (workspace_id,payment_method) do nothing;

  return new;
end;
$$;

drop trigger if exists seed_workspace_accounting_mappings_after_coa on public.workspaces;
create trigger seed_workspace_accounting_mappings_after_coa
  after insert on public.workspaces
  for each row execute function public.seed_workspace_accounting_mappings();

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
  cogs_value numeric(16,2);
  entry_number text;
begin
  select * into sale_row from public.sales where id=p_sale_id;
  if not found then raise exception 'Transaksi penjualan tidak ditemukan.'; end if;
  if sale_row.status <> 'completed' then raise exception 'Hanya penjualan aktif yang dapat dijurnal.'; end if;

  select pm.account_id into cash_account
  from public.accounting_payment_mappings pm
  join public.chart_of_accounts coa on coa.id=pm.account_id and coa.workspace_id=pm.workspace_id
  where pm.workspace_id=sale_row.workspace_id and pm.payment_method=sale_row.payment_method
    and coa.account_type='asset' and coa.is_active;
  if cash_account is null then
    select id into cash_account from public.chart_of_accounts
    where workspace_id=sale_row.workspace_id
      and code=case when sale_row.payment_method='cash' then '1001' else '1002' end
      and account_type='asset' and is_active;
  end if;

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
    select id into journal_id from public.journal_entries
    where workspace_id=sale_row.workspace_id and source_type='sale' and source_id=sale_row.id;
    return journal_id;
  end if;

  select coalesce(sum(unit_cost*quantity),0) into cogs_value
  from public.sale_items where sale_id=sale_row.id;

  entry_number := 'JU-' || to_char(sale_row.created_at at time zone 'Asia/Jakarta','YYMMDD') || '-' ||
    upper(substr(replace(gen_random_uuid()::text,'-',''),1,6));
  insert into public.journal_entries(workspace_id,entry_no,entry_date,description,source_type,source_id,status,created_by,posted_at)
  values(sale_row.workspace_id,entry_number,(sale_row.created_at at time zone 'Asia/Jakarta')::date,
    'Penjualan '||sale_row.invoice_no,'sale',sale_row.id,'posted',sale_row.created_by,now())
  returning id into journal_id;

  insert into public.journal_lines(workspace_id,journal_entry_id,account_id,description,debit,credit)
  values(sale_row.workspace_id,journal_id,cash_account,'Penerimaan penjualan '||sale_row.invoice_no,sale_row.total,0);
  if sale_row.discount>0 then
    insert into public.journal_lines(workspace_id,journal_entry_id,account_id,description,debit,credit)
    values(sale_row.workspace_id,journal_id,discount_account,'Potongan penjualan '||sale_row.invoice_no,sale_row.discount,0);
  end if;
  insert into public.journal_lines(workspace_id,journal_entry_id,account_id,description,debit,credit)
  values(sale_row.workspace_id,journal_id,revenue_account,'Pendapatan penjualan '||sale_row.invoice_no,0,sale_row.subtotal);

  if cogs_value>0 then
    insert into public.journal_lines(workspace_id,journal_entry_id,account_id,description,debit,credit)
    values
      (sale_row.workspace_id,journal_id,cogs_account,'HPP penjualan '||sale_row.invoice_no,cogs_value,0),
      (sale_row.workspace_id,journal_id,inventory_account,'Pengurangan persediaan '||sale_row.invoice_no,0,cogs_value);
  end if;
  return journal_id;
end;
$$;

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

  select em.account_id into debit_account
  from public.accounting_expense_mappings em
  join public.chart_of_accounts coa on coa.id=em.account_id and coa.workspace_id=em.workspace_id
  where em.workspace_id=expense_row.workspace_id
    and em.category_key=lower(trim(expense_row.category))
    and coa.account_type='expense' and coa.is_active;
  if debit_account is null then
    select id into debit_account from public.chart_of_accounts
    where workspace_id=expense_row.workspace_id and code='5002'
      and account_type='expense' and is_active;
  end if;

  select pm.account_id into credit_account
  from public.accounting_payment_mappings pm
  join public.chart_of_accounts coa on coa.id=pm.account_id and coa.workspace_id=pm.workspace_id
  where pm.workspace_id=expense_row.workspace_id and pm.payment_method=expense_row.payment_method
    and coa.account_type='asset' and coa.is_active;
  if credit_account is null then
    select id into credit_account from public.chart_of_accounts
    where workspace_id=expense_row.workspace_id
      and code=case when expense_row.payment_method='cash' then '1001' else '1002' end
      and account_type='asset' and is_active;
  end if;

  if debit_account is null or credit_account is null then
    raise exception 'Pemetaan akun pengeluaran atau pembayaran belum tersedia. Periksa pengaturan akuntansi.';
  end if;

  if exists(select 1 from public.journal_entries where workspace_id=expense_row.workspace_id and source_type='expense' and source_id=expense_row.id) then
    select id into journal_id from public.journal_entries
    where workspace_id=expense_row.workspace_id and source_type='expense' and source_id=expense_row.id;
    return journal_id;
  end if;

  entry_number := 'JU-' || to_char(expense_row.expense_date,'YYMMDD') || '-' ||
    upper(substr(replace(gen_random_uuid()::text,'-',''),1,6));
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

commit;
