-- MODUDECK 018: accounting foundation (chart of accounts + journal ledger)
-- Safe additive migration. Existing POS tables and transactions are not modified.
begin;

create table if not exists public.chart_of_accounts (
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references public.workspaces(id) on delete cascade,
  code text not null,
  name text not null,
  account_type text not null check (account_type in ('asset','liability','equity','revenue','expense')),
  normal_balance text not null check (normal_balance in ('debit','credit')),
  is_system boolean not null default false,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (workspace_id, code),
  unique (id, workspace_id)
);

create table if not exists public.journal_entries (
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references public.workspaces(id) on delete cascade,
  entry_no text not null,
  entry_date date not null default (now() at time zone 'Asia/Jakarta')::date,
  description text not null,
  source_type text,
  source_id uuid,
  status text not null default 'draft' check (status in ('draft','posted','reversed')),
  created_by uuid references auth.users(id),
  created_at timestamptz not null default now(),
  posted_at timestamptz,
  unique (workspace_id, entry_no),
  unique (id, workspace_id)
);

create unique index if not exists journal_entries_source_unique
  on public.journal_entries(workspace_id, source_type, source_id)
  where source_type is not null and source_id is not null;

create table if not exists public.journal_lines (
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null,
  journal_entry_id uuid not null,
  account_id uuid not null,
  description text,
  debit numeric(16,2) not null default 0 check (debit >= 0),
  credit numeric(16,2) not null default 0 check (credit >= 0),
  created_at timestamptz not null default now(),
  check ((debit > 0 and credit = 0) or (credit > 0 and debit = 0)),
  foreign key (journal_entry_id, workspace_id)
    references public.journal_entries(id, workspace_id) on delete cascade,
  foreign key (account_id, workspace_id)
    references public.chart_of_accounts(id, workspace_id)
);

create index if not exists chart_of_accounts_workspace_idx
  on public.chart_of_accounts(workspace_id, account_type, code);
create index if not exists journal_entries_workspace_date_idx
  on public.journal_entries(workspace_id, entry_date desc, created_at desc);
create index if not exists journal_lines_entry_idx
  on public.journal_lines(journal_entry_id, workspace_id);
create index if not exists journal_lines_account_idx
  on public.journal_lines(account_id, workspace_id);

alter table public.chart_of_accounts enable row level security;
alter table public.journal_entries enable row level security;
alter table public.journal_lines enable row level security;

drop policy if exists "Members can read workspace chart of accounts" on public.chart_of_accounts;
create policy "Members can read workspace chart of accounts"
  on public.chart_of_accounts for select to authenticated
  using (public.is_workspace_member(workspace_id));

drop policy if exists "Members can read workspace journal entries" on public.journal_entries;
create policy "Members can read workspace journal entries"
  on public.journal_entries for select to authenticated
  using (public.is_workspace_member(workspace_id));

drop policy if exists "Members can read workspace journal lines" on public.journal_lines;
create policy "Members can read workspace journal lines"
  on public.journal_lines for select to authenticated
  using (public.is_workspace_member(workspace_id));

grant select on public.chart_of_accounts, public.journal_entries, public.journal_lines to authenticated;

create or replace function public.seed_workspace_chart_of_accounts(target_workspace uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not exists (select 1 from public.workspaces w where w.id = target_workspace) then
    raise exception 'Workspace tidak ditemukan.';
  end if;
  if auth.uid() is not null and not public.is_workspace_admin(target_workspace) then
    raise exception 'Hanya owner atau admin workspace yang dapat menyiapkan daftar akun.';
  end if;

  insert into public.chart_of_accounts
    (workspace_id, code, name, account_type, normal_balance, is_system)
  values
    (target_workspace, '1001', 'Kas', 'asset', 'debit', true),
    (target_workspace, '1002', 'Bank', 'asset', 'debit', true),
    (target_workspace, '1003', 'Piutang Usaha', 'asset', 'debit', true),
    (target_workspace, '1004', 'Persediaan', 'asset', 'debit', true),
    (target_workspace, '1501', 'Peralatan', 'asset', 'debit', true),
    (target_workspace, '1599', 'Akumulasi Penyusutan', 'asset', 'credit', true),
    (target_workspace, '2001', 'Utang Usaha', 'liability', 'credit', true),
    (target_workspace, '3001', 'Modal', 'equity', 'credit', true),
    (target_workspace, '3002', 'Saldo Laba', 'equity', 'credit', true),
    (target_workspace, '4001', 'Pendapatan Penjualan', 'revenue', 'credit', true),
    (target_workspace, '4002', 'Pendapatan Tiket dan Wisata', 'revenue', 'credit', true),
    (target_workspace, '4003', 'Pendapatan Outbound', 'revenue', 'credit', true),
    (target_workspace, '5001', 'Harga Pokok Penjualan', 'expense', 'debit', true),
    (target_workspace, '5002', 'Beban Operasional', 'expense', 'debit', true),
    (target_workspace, '5003', 'Beban Gaji', 'expense', 'debit', true),
    (target_workspace, '5004', 'Beban Penyusutan', 'expense', 'debit', true)
  on conflict (workspace_id, code) do nothing;
end;
$$;

revoke all on function public.seed_workspace_chart_of_accounts(uuid) from public;
grant execute on function public.seed_workspace_chart_of_accounts(uuid) to authenticated;

create or replace function public.seed_chart_of_accounts_after_workspace_insert()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform public.seed_workspace_chart_of_accounts(new.id);
  return new;
end;
$$;

drop trigger if exists seed_chart_of_accounts_after_workspace_insert on public.workspaces;
create trigger seed_chart_of_accounts_after_workspace_insert
  after insert on public.workspaces
  for each row execute function public.seed_chart_of_accounts_after_workspace_insert();

-- Backfill existing workspaces, including the current Lontar Sewu workspace.
do $$
declare
  workspace_row record;
begin
  for workspace_row in select id from public.workspaces loop
    perform public.seed_workspace_chart_of_accounts(workspace_row.id);
  end loop;
end;
$$;

commit;
