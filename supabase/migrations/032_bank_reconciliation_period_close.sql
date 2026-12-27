-- MODUDECK POS 032: bank reconciliation and controlled accounting-period close.
-- Additive only. Reconciled statements and closed periods are immutable through app RPCs.
begin;

-- Correct the 031 balance read model: LEFT JOIN rows without a posted journal
-- must not contribute to cumulative debit/credit totals.
create or replace function public.get_workspace_accounting_balances(
  p_workspace_id uuid,
  p_date_from date,
  p_date_to date
)
returns table (
  account_id uuid, account_code text, account_name text, account_type text,
  normal_balance text, opening_debit numeric, opening_credit numeric,
  period_debit numeric, period_credit numeric, closing_debit numeric, closing_credit numeric
)
language plpgsql security definer set search_path = ''
as $$
begin
  if auth.uid() is null or not public.is_workspace_admin(p_workspace_id) then
    raise exception 'Hanya Owner atau Admin workspace yang dapat melihat laporan akuntansi.';
  end if;
  if p_date_from is null or p_date_to is null or p_date_from > p_date_to then
    raise exception 'Rentang tanggal laporan tidak valid.';
  end if;
  return query
  select coa.id,coa.code,coa.name,coa.account_type,coa.normal_balance,
    coalesce(sum(jl.debit) filter(where je.id is not null and je.entry_date<p_date_from),0)::numeric,
    coalesce(sum(jl.credit) filter(where je.id is not null and je.entry_date<p_date_from),0)::numeric,
    coalesce(sum(jl.debit) filter(where je.id is not null and je.entry_date between p_date_from and p_date_to),0)::numeric,
    coalesce(sum(jl.credit) filter(where je.id is not null and je.entry_date between p_date_from and p_date_to),0)::numeric,
    coalesce(sum(jl.debit) filter(where je.id is not null),0)::numeric,
    coalesce(sum(jl.credit) filter(where je.id is not null),0)::numeric
  from public.chart_of_accounts coa
  left join public.journal_lines jl on jl.account_id=coa.id and jl.workspace_id=coa.workspace_id
  left join public.journal_entries je on je.id=jl.journal_entry_id and je.workspace_id=jl.workspace_id
    and je.status='posted' and je.entry_date<=p_date_to
  where coa.workspace_id=p_workspace_id
  group by coa.id,coa.code,coa.name,coa.account_type,coa.normal_balance
  order by coa.code;
end;
$$;
revoke all on function public.get_workspace_accounting_balances(uuid,date,date) from public,anon;
grant execute on function public.get_workspace_accounting_balances(uuid,date,date) to authenticated;

create table if not exists public.accounting_periods (
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references public.workspaces(id) on delete cascade,
  period_code text not null check(length(trim(period_code)) between 1 and 40),
  period_start date not null,
  period_end date not null,
  status text not null default 'open' check(status in ('open','closed')),
  notes text,
  created_by uuid references auth.users(id),
  created_at timestamptz not null default now(),
  closed_by uuid references auth.users(id),
  closed_at timestamptz,
  unique(workspace_id,period_code),
  unique(id,workspace_id),
  check(period_end>=period_start),
  check((status='open' and closed_by is null and closed_at is null) or (status='closed' and closed_by is not null and closed_at is not null))
);
create index if not exists accounting_periods_workspace_dates_idx
  on public.accounting_periods(workspace_id,period_start,period_end);

create table if not exists public.accounting_period_events (
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null,
  accounting_period_id uuid not null,
  event_type text not null check(event_type in ('created','closed','reopened')),
  actor_id uuid references auth.users(id),
  reason text,
  details jsonb not null default '{}'::jsonb,
  occurred_at timestamptz not null default now(),
  foreign key(accounting_period_id,workspace_id) references public.accounting_periods(id,workspace_id) on delete cascade
);
create index if not exists accounting_period_events_period_idx
  on public.accounting_period_events(workspace_id,accounting_period_id,occurred_at desc);

create table if not exists public.accounting_bank_reconciliations (
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references public.workspaces(id) on delete cascade,
  account_id uuid not null,
  period_start date not null,
  period_end date not null,
  statement_opening_balance numeric(16,2) not null,
  statement_closing_balance numeric(16,2) not null,
  status text not null default 'draft' check(status in ('draft','reconciled')),
  created_by uuid references auth.users(id),
  created_at timestamptz not null default now(),
  reconciled_by uuid references auth.users(id),
  reconciled_at timestamptz,
  unique(id,workspace_id),
  unique(workspace_id,account_id,period_start,period_end),
  foreign key(account_id,workspace_id) references public.chart_of_accounts(id,workspace_id),
  check(period_end>=period_start),
  check((status='draft' and reconciled_by is null and reconciled_at is null) or (status='reconciled' and reconciled_by is not null and reconciled_at is not null))
);
create index if not exists accounting_bank_reconciliations_workspace_idx
  on public.accounting_bank_reconciliations(workspace_id,period_end desc);

do $journal_line_unique$
begin
  if not exists(select 1 from pg_constraint where conrelid='public.journal_lines'::regclass and conname='journal_lines_id_workspace_unique') then
    alter table public.journal_lines add constraint journal_lines_id_workspace_unique unique(id,workspace_id);
  end if;
end
$journal_line_unique$;

create table if not exists public.accounting_bank_statement_lines (
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null,
  reconciliation_id uuid not null,
  transaction_date date not null,
  description text not null check(length(trim(description)) between 1 and 240),
  reference text,
  statement_debit numeric(16,2) not null default 0 check(statement_debit>=0),
  statement_credit numeric(16,2) not null default 0 check(statement_credit>=0),
  matched_journal_line_id uuid,
  created_at timestamptz not null default now(),
  foreign key(reconciliation_id,workspace_id)
    references public.accounting_bank_reconciliations(id,workspace_id) on delete cascade,
  foreign key(matched_journal_line_id,workspace_id)
    references public.journal_lines(id,workspace_id),
  check((statement_debit>0 and statement_credit=0) or (statement_credit>0 and statement_debit=0))
);
create unique index if not exists accounting_bank_statement_lines_match_unique
  on public.accounting_bank_statement_lines(workspace_id,matched_journal_line_id)
  where matched_journal_line_id is not null;
create index if not exists accounting_bank_statement_lines_reconciliation_idx
  on public.accounting_bank_statement_lines(workspace_id,reconciliation_id,transaction_date);

create table if not exists public.accounting_bank_reconciliation_events (
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null,
  reconciliation_id uuid not null,
  event_type text not null check(event_type in ('created','statement_line_added','line_matched','line_unmatched','reconciled','reopened')),
  actor_id uuid references auth.users(id),
  details jsonb not null default '{}'::jsonb,
  occurred_at timestamptz not null default now(),
  foreign key(reconciliation_id,workspace_id)
    references public.accounting_bank_reconciliations(id,workspace_id) on delete cascade
);
create index if not exists accounting_bank_reconciliation_events_idx
  on public.accounting_bank_reconciliation_events(workspace_id,reconciliation_id,occurred_at desc);

alter table public.accounting_periods enable row level security;
alter table public.accounting_period_events enable row level security;
alter table public.accounting_bank_reconciliations enable row level security;
alter table public.accounting_bank_statement_lines enable row level security;
alter table public.accounting_bank_reconciliation_events enable row level security;

drop policy if exists "Workspace admins read accounting periods" on public.accounting_periods;
create policy "Workspace admins read accounting periods" on public.accounting_periods
  for select to authenticated using(public.is_workspace_admin(workspace_id));
drop policy if exists "Workspace admins read accounting period events" on public.accounting_period_events;
create policy "Workspace admins read accounting period events" on public.accounting_period_events
  for select to authenticated using(public.is_workspace_admin(workspace_id));
drop policy if exists "Workspace admins read bank reconciliations" on public.accounting_bank_reconciliations;
create policy "Workspace admins read bank reconciliations" on public.accounting_bank_reconciliations
  for select to authenticated using(public.is_workspace_admin(workspace_id));
drop policy if exists "Workspace admins read bank statement lines" on public.accounting_bank_statement_lines;
create policy "Workspace admins read bank statement lines" on public.accounting_bank_statement_lines
  for select to authenticated using(public.is_workspace_admin(workspace_id));
drop policy if exists "Workspace admins read bank reconciliation events" on public.accounting_bank_reconciliation_events;
create policy "Workspace admins read bank reconciliation events" on public.accounting_bank_reconciliation_events
  for select to authenticated using(public.is_workspace_admin(workspace_id));

revoke all on public.accounting_periods,public.accounting_period_events,
  public.accounting_bank_reconciliations,public.accounting_bank_statement_lines,
  public.accounting_bank_reconciliation_events from public,anon,authenticated;
grant select on public.accounting_periods,public.accounting_period_events,
  public.accounting_bank_reconciliations,public.accounting_bank_statement_lines,
  public.accounting_bank_reconciliation_events to authenticated;

-- A closed period is immutable for both journal headers and journal lines.
create or replace function public.guard_closed_accounting_period_journal()
returns trigger language plpgsql security definer set search_path=''
as $$
declare
  v_workspace uuid;
  v_entry_date date;
  v_entry_id uuid;
  v_account_id uuid;
  v_period_status text;
  v_reconciliation_status text;
begin
  if tg_table_name='journal_entries' then
    if tg_op in ('UPDATE','DELETE') then
      select p.status into v_period_status from public.accounting_periods p
      where p.workspace_id=old.workspace_id and old.entry_date between p.period_start and p.period_end
      for share;
      if v_period_status='closed' then
        raise exception 'Periode akuntansi asal sudah ditutup. Jurnal tidak dapat dipindahkan atau diubah.';
      end if;
      v_reconciliation_status:=null;
      select r.status into v_reconciliation_status
      from public.journal_lines jl
      join public.accounting_bank_reconciliations r
        on r.workspace_id=jl.workspace_id and r.account_id=jl.account_id
      where jl.workspace_id=old.workspace_id and jl.journal_entry_id=old.id
        and r.status='reconciled' and old.entry_date between r.period_start and r.period_end
      limit 1 for share of r;
      if v_reconciliation_status='reconciled' then
        raise exception 'Jurnal terkait rekonsiliasi bank final. Buka kembali rekonsiliasi terlebih dahulu.';
      end if;
    end if;
    if tg_op in ('INSERT','UPDATE') then
      v_period_status:=null;
      select p.status into v_period_status from public.accounting_periods p
      where p.workspace_id=new.workspace_id and new.entry_date between p.period_start and p.period_end
      for share;
      if v_period_status='closed' then
        raise exception 'Periode akuntansi sudah ditutup. Jurnal pada periode ini tidak dapat diubah.';
      end if;
    end if;
  else
    if tg_op in ('UPDATE','DELETE') then
      select je.entry_date into v_entry_date from public.journal_entries je
      where je.id=old.journal_entry_id and je.workspace_id=old.workspace_id;
      v_period_status:=null;
      select p.status into v_period_status from public.accounting_periods p
      where p.workspace_id=old.workspace_id and v_entry_date between p.period_start and p.period_end
      for share;
      if v_period_status='closed' then
        raise exception 'Periode akuntansi asal sudah ditutup. Mutasi jurnal tidak dapat diubah.';
      end if;
      v_reconciliation_status:=null;
      select r.status into v_reconciliation_status
      from public.journal_entries je
      join public.accounting_bank_reconciliations r
        on r.workspace_id=je.workspace_id and r.account_id=old.account_id
      where je.id=old.journal_entry_id and je.workspace_id=old.workspace_id
        and je.status in ('posted','reversed') and r.status='reconciled'
        and je.entry_date between r.period_start and r.period_end
      limit 1 for share of r;
      if v_reconciliation_status='reconciled' then
        raise exception 'Mutasi bank sudah direkonsiliasi. Buka kembali rekonsiliasi terlebih dahulu.';
      end if;
    end if;
    if tg_op in ('INSERT','UPDATE') then
      select je.entry_date into v_entry_date from public.journal_entries je
      where je.id=new.journal_entry_id and je.workspace_id=new.workspace_id;
      v_period_status:=null;
      select p.status into v_period_status from public.accounting_periods p
      where p.workspace_id=new.workspace_id and v_entry_date between p.period_start and p.period_end
      for share;
      if v_period_status='closed' then
        raise exception 'Periode akuntansi sudah ditutup. Mutasi jurnal tidak dapat diubah.';
      end if;
      v_reconciliation_status:=null;
      select r.status into v_reconciliation_status
      from public.journal_entries je
      join public.accounting_bank_reconciliations r
        on r.workspace_id=je.workspace_id and r.account_id=new.account_id
      where je.id=new.journal_entry_id and je.workspace_id=new.workspace_id
        and je.status in ('posted','reversed') and r.status='reconciled'
        and je.entry_date between r.period_start and r.period_end
      limit 1 for share of r;
      if v_reconciliation_status='reconciled' then
        raise exception 'Mutasi bank sudah direkonsiliasi. Buka kembali rekonsiliasi terlebih dahulu.';
      end if;
    end if;
  end if;
  if tg_op='DELETE' then return old; end if;
  return new;
end;
$$;

revoke all on function public.guard_closed_accounting_period_journal() from public,anon,authenticated;

drop trigger if exists journal_entries_closed_period_guard on public.journal_entries;
create trigger journal_entries_closed_period_guard
before insert or update or delete on public.journal_entries
for each row execute function public.guard_closed_accounting_period_journal();
drop trigger if exists journal_lines_closed_period_guard on public.journal_lines;
create trigger journal_lines_closed_period_guard
before insert or update or delete on public.journal_lines
for each row execute function public.guard_closed_accounting_period_journal();

create or replace function public.create_workspace_accounting_period(
  p_workspace_id uuid,p_period_code text,p_period_start date,p_period_end date,p_notes text default null
) returns uuid language plpgsql security definer set search_path=''
as $$
declare v_id uuid; v_code text:=trim(coalesce(p_period_code,''));
begin
  if auth.uid() is null or not public.is_workspace_admin(p_workspace_id) then
    raise exception 'Hanya Owner atau Admin yang dapat membuat periode akuntansi.';
  end if;
  if length(v_code) not between 1 and 40 or p_period_start is null or p_period_end is null or p_period_end<p_period_start then
    raise exception 'Kode atau rentang periode akuntansi tidak valid.';
  end if;
  perform pg_advisory_xact_lock(hashtext(p_workspace_id::text),hashtext('accounting-period-create'));
  if exists(select 1 from public.accounting_periods p where p.workspace_id=p_workspace_id
    and daterange(p.period_start,p.period_end,'[]') && daterange(p_period_start,p_period_end,'[]')) then
    raise exception 'Rentang periode bertumpang tindih dengan periode akuntansi yang sudah ada.';
  end if;
  insert into public.accounting_periods(workspace_id,period_code,period_start,period_end,notes,created_by)
  values(p_workspace_id,v_code,p_period_start,p_period_end,nullif(trim(p_notes),''),auth.uid())
  returning id into v_id;
  insert into public.accounting_period_events(workspace_id,accounting_period_id,event_type,actor_id,reason)
  values(p_workspace_id,v_id,'created',auth.uid(),nullif(trim(p_notes),''));
  return v_id;
end;
$$;

create or replace function public.close_workspace_accounting_period(
  p_workspace_id uuid,p_period_id uuid,p_reason text default null
) returns void language plpgsql security definer set search_path=''
as $$
declare p public.accounting_periods%rowtype; v_bad bigint; v_drafts bigint; v_unreconciled bigint;
begin
  if auth.uid() is null or not public.is_workspace_admin(p_workspace_id) then
    raise exception 'Hanya Owner atau Admin yang dapat menutup periode akuntansi.';
  end if;
  select * into p from public.accounting_periods where id=p_period_id and workspace_id=p_workspace_id for update;
  if not found then raise exception 'Periode akuntansi tidak ditemukan.'; end if;
  if p.status<>'open' then raise exception 'Periode sudah ditutup.'; end if;

  select count(*) into v_drafts from public.journal_entries
  where workspace_id=p_workspace_id and entry_date between p.period_start and p.period_end and status='draft';
  if v_drafts>0 then raise exception 'Masih ada % jurnal Draft dalam periode. Selesaikan atau hapus melalui prosedur yang sah sebelum menutup.',v_drafts; end if;

  select count(*) into v_bad from public.journal_entries je
  left join (select journal_entry_id,workspace_id,count(*) line_count,sum(debit) debit_total,sum(credit) credit_total
    from public.journal_lines group by journal_entry_id,workspace_id) jl
    on jl.journal_entry_id=je.id and jl.workspace_id=je.workspace_id
  where je.workspace_id=p_workspace_id and je.entry_date between p.period_start and p.period_end
    and je.status in ('posted','reversed')
    and (coalesce(jl.line_count,0)=0 or coalesce(jl.debit_total,0)<>coalesce(jl.credit_total,0));
  if v_bad>0 then raise exception 'Ada % jurnal terposting/dibalik yang kosong atau tidak seimbang.',v_bad; end if;

  if exists(select 1 from public.cash_shifts s where s.workspace_id=p_workspace_id
    and s.status='open' and s.opened_at::date<=p.period_end) then
    raise exception 'Masih ada shift kasir terbuka. Tutup shift terlebih dahulu sebelum menutup periode.';
  end if;

  if exists(select 1 from public.sales s where s.workspace_id=p_workspace_id and s.status='completed'
    and (s.created_at at time zone 'Asia/Jakarta')::date between p.period_start and p.period_end
    and (select count(*) from public.journal_entries je where je.workspace_id=s.workspace_id
      and je.source_type='sale' and je.source_id=s.id and je.status='posted')<>1) then
    raise exception 'Ada penjualan aktif tanpa tepat satu jurnal terposting pada periode ini.';
  end if;
  if exists(select 1 from public.expenses e where e.workspace_id=p_workspace_id and e.status='active'
    and e.expense_date between p.period_start and p.period_end
    and (select count(*) from public.journal_entries je where je.workspace_id=e.workspace_id
      and je.source_type='expense' and je.source_id=e.id and je.status='posted')<>1) then
    raise exception 'Ada pengeluaran aktif tanpa tepat satu jurnal terposting pada periode ini.';
  end if;

  select count(*) into v_unreconciled from public.accounting_bank_reconciliations r
  where r.workspace_id=p_workspace_id and r.status='draft'
    and daterange(r.period_start,r.period_end,'[]') && daterange(p.period_start,p.period_end,'[]');
  if v_unreconciled>0 then
    raise exception 'Masih ada % rekonsiliasi bank Draft pada rentang periode ini.',v_unreconciled;
  end if;

  update public.accounting_periods set status='closed',closed_by=auth.uid(),closed_at=now()
  where id=p_period_id and workspace_id=p_workspace_id;
  insert into public.accounting_period_events(workspace_id,accounting_period_id,event_type,actor_id,reason,details)
  values(p_workspace_id,p_period_id,'closed',auth.uid(),nullif(trim(p_reason),''),jsonb_build_object('draft_journals',v_drafts,'unbalanced_journals',v_bad));
end;
$$;

create or replace function public.reopen_workspace_accounting_period(
  p_workspace_id uuid,p_period_id uuid,p_reason text
) returns void language plpgsql security definer set search_path=''
as $$
declare p public.accounting_periods%rowtype;
begin
  if auth.uid() is null or not public.is_workspace_admin(p_workspace_id) then
    raise exception 'Hanya Owner atau Admin yang dapat membuka kembali periode akuntansi.';
  end if;
  if length(trim(coalesce(p_reason,'')))<10 then
    raise exception 'Alasan membuka kembali periode minimal 10 karakter.';
  end if;
  select * into p from public.accounting_periods where id=p_period_id and workspace_id=p_workspace_id for update;
  if not found then raise exception 'Periode akuntansi tidak ditemukan.'; end if;
  if p.status<>'closed' then raise exception 'Periode belum ditutup.'; end if;
  if exists(select 1 from public.accounting_periods later
    where later.workspace_id=p_workspace_id and later.status='closed' and later.period_start>p.period_end) then
    raise exception 'Periode tidak dapat dibuka karena ada periode setelahnya yang sudah ditutup.';
  end if;
  update public.accounting_periods set status='open',closed_by=null,closed_at=null
  where id=p_period_id and workspace_id=p_workspace_id;
  insert into public.accounting_period_events(workspace_id,accounting_period_id,event_type,actor_id,reason)
  values(p_workspace_id,p_period_id,'reopened',auth.uid(),trim(p_reason));
end;
$$;

create or replace function public.reopen_workspace_bank_reconciliation(
  p_workspace_id uuid,p_reconciliation_id uuid,p_reason text
) returns void language plpgsql security definer set search_path=''
as $$
declare r public.accounting_bank_reconciliations%rowtype;
begin
  if auth.uid() is null or not public.is_workspace_admin(p_workspace_id) then
    raise exception 'Hanya Owner atau Admin yang dapat membuka kembali rekonsiliasi bank.';
  end if;
  if length(trim(coalesce(p_reason,'')))<10 then
    raise exception 'Alasan membuka kembali rekonsiliasi minimal 10 karakter.';
  end if;
  select * into r from public.accounting_bank_reconciliations
  where id=p_reconciliation_id and workspace_id=p_workspace_id for update;
  if not found or r.status<>'reconciled' then raise exception 'Rekonsiliasi tidak ditemukan atau belum final.'; end if;
  if exists(select 1 from public.accounting_periods p where p.workspace_id=p_workspace_id and p.status='closed'
    and daterange(p.period_start,p.period_end,'[]') && daterange(r.period_start,r.period_end,'[]')) then
    raise exception 'Periode akuntansi masih tertutup. Buka periode terlebih dahulu.';
  end if;
  if exists(select 1 from public.accounting_bank_reconciliations later
    where later.workspace_id=p_workspace_id and later.account_id=r.account_id and later.status='reconciled'
      and later.period_start>r.period_end) then
    raise exception 'Rekonsiliasi tidak dapat dibuka karena ada rekonsiliasi setelahnya yang sudah final.';
  end if;
  update public.accounting_bank_reconciliations set status='draft',reconciled_by=null,reconciled_at=null
  where id=r.id and workspace_id=p_workspace_id;
  insert into public.accounting_bank_reconciliation_events(workspace_id,reconciliation_id,event_type,actor_id,details)
  values(p_workspace_id,r.id,'reopened',auth.uid(),jsonb_build_object('reason',trim(p_reason)));
end;
$$;

create or replace function public.create_workspace_bank_reconciliation(
  p_workspace_id uuid,p_account_id uuid,p_period_start date,p_period_end date,
  p_statement_opening_balance numeric,p_statement_closing_balance numeric
) returns uuid language plpgsql security definer set search_path=''
as $$
declare v_id uuid;
begin
  if auth.uid() is null or not public.is_workspace_admin(p_workspace_id) then
    raise exception 'Hanya Owner atau Admin yang dapat membuat rekonsiliasi bank.';
  end if;
  if p_period_start is null or p_period_end is null or p_period_end<p_period_start
    or p_statement_opening_balance is null or p_statement_closing_balance is null
    or p_statement_opening_balance<>round(p_statement_opening_balance,2)
    or p_statement_closing_balance<>round(p_statement_closing_balance,2) then
    raise exception 'Tanggal atau saldo rekening koran tidak valid.';
  end if;
  if not exists(select 1 from public.chart_of_accounts a where a.id=p_account_id and a.workspace_id=p_workspace_id
    and a.account_type='asset' and a.normal_balance='debit' and a.is_active) then
    raise exception 'Pilih akun bank aktif dengan saldo normal debit pada workspace ini.';
  end if;
  perform pg_advisory_xact_lock(hashtext(p_workspace_id::text),hashtext(p_account_id::text));
  if exists(select 1 from public.accounting_periods p where p.workspace_id=p_workspace_id
    and p.status='closed' and daterange(p.period_start,p.period_end,'[]') && daterange(p_period_start,p_period_end,'[]')) then
    raise exception 'Tidak dapat merekonsiliasi rentang yang berada pada periode tertutup.';
  end if;
  if exists(select 1 from public.accounting_bank_reconciliations r where r.workspace_id=p_workspace_id
    and r.account_id=p_account_id and daterange(r.period_start,r.period_end,'[]') && daterange(p_period_start,p_period_end,'[]')) then
    raise exception 'Rentang tanggal bertumpang tindih dengan rekonsiliasi bank lain pada akun ini.';
  end if;
  insert into public.accounting_bank_reconciliations(
    workspace_id,account_id,period_start,period_end,statement_opening_balance,statement_closing_balance,created_by
  ) values(p_workspace_id,p_account_id,p_period_start,p_period_end,p_statement_opening_balance,p_statement_closing_balance,auth.uid())
  returning id into v_id;
  insert into public.accounting_bank_reconciliation_events(workspace_id,reconciliation_id,event_type,actor_id,details)
  values(p_workspace_id,v_id,'created',auth.uid(),jsonb_build_object('account_id',p_account_id,'period_start',p_period_start,'period_end',p_period_end));
  return v_id;
end;
$$;

create or replace function public.add_workspace_bank_statement_line(
  p_workspace_id uuid,p_reconciliation_id uuid,p_transaction_date date,p_description text,
  p_reference text,p_statement_debit numeric,p_statement_credit numeric
) returns uuid language plpgsql security definer set search_path=''
as $$
declare r public.accounting_bank_reconciliations%rowtype; v_id uuid;
begin
  if auth.uid() is null or not public.is_workspace_admin(p_workspace_id) then
    raise exception 'Hanya Owner atau Admin yang dapat menambahkan mutasi rekening koran.';
  end if;
  select * into r from public.accounting_bank_reconciliations
  where id=p_reconciliation_id and workspace_id=p_workspace_id for update;
  if not found or r.status<>'draft' then raise exception 'Rekonsiliasi tidak ditemukan atau sudah final.'; end if;
  if p_transaction_date not between r.period_start and r.period_end
    or length(trim(coalesce(p_description,''))) not between 1 and 240
    or p_statement_debit is null or p_statement_credit is null
    or p_statement_debit<0 or p_statement_credit<0
    or ((p_statement_debit>0)::integer + (p_statement_credit>0)::integer)<>1
    or p_statement_debit<>round(p_statement_debit,2) or p_statement_credit<>round(p_statement_credit,2) then
    raise exception 'Tanggal, keterangan, atau nilai debit/kredit rekening koran tidak valid.';
  end if;
  insert into public.accounting_bank_statement_lines(
    workspace_id,reconciliation_id,transaction_date,description,reference,statement_debit,statement_credit
  ) values(p_workspace_id,p_reconciliation_id,p_transaction_date,trim(p_description),nullif(trim(p_reference),''),p_statement_debit,p_statement_credit)
  returning id into v_id;
  insert into public.accounting_bank_reconciliation_events(workspace_id,reconciliation_id,event_type,actor_id,details)
  values(p_workspace_id,p_reconciliation_id,'statement_line_added',auth.uid(),jsonb_build_object('statement_line_id',v_id));
  return v_id;
end;
$$;

create or replace function public.get_workspace_bank_reconciliation_candidates(
  p_workspace_id uuid,p_reconciliation_id uuid
) returns table(journal_line_id uuid,entry_date date,entry_no text,description text,debit numeric,credit numeric,is_matched boolean)
language plpgsql security definer set search_path=''
as $$
declare r public.accounting_bank_reconciliations%rowtype;
begin
  if auth.uid() is null or not public.is_workspace_admin(p_workspace_id) then
    raise exception 'Hanya Owner atau Admin yang dapat melihat kandidat rekonsiliasi bank.';
  end if;
  select * into r from public.accounting_bank_reconciliations
  where id=p_reconciliation_id and workspace_id=p_workspace_id;
  if not found then raise exception 'Rekonsiliasi tidak ditemukan.'; end if;
  return query
  select jl.id,je.entry_date,je.entry_no,coalesce(jl.description,je.description),jl.debit,jl.credit,
    exists(select 1 from public.accounting_bank_statement_lines sl
      where sl.workspace_id=p_workspace_id and sl.matched_journal_line_id=jl.id)
  from public.journal_lines jl
  join public.journal_entries je on je.id=jl.journal_entry_id and je.workspace_id=jl.workspace_id
  where jl.workspace_id=p_workspace_id and jl.account_id=r.account_id
    and je.status='posted' and je.entry_date between r.period_start and r.period_end
  order by je.entry_date,je.created_at,jl.id;
end;
$$;

create or replace function public.match_workspace_bank_statement_line(
  p_workspace_id uuid,p_statement_line_id uuid,p_journal_line_id uuid
) returns void language plpgsql security definer set search_path=''
as $$
declare sl public.accounting_bank_statement_lines%rowtype; r public.accounting_bank_reconciliations%rowtype;
  jl public.journal_lines%rowtype; je public.journal_entries%rowtype;
begin
  if auth.uid() is null or not public.is_workspace_admin(p_workspace_id) then
    raise exception 'Hanya Owner atau Admin yang dapat mencocokkan mutasi bank.';
  end if;
  select * into sl from public.accounting_bank_statement_lines where id=p_statement_line_id and workspace_id=p_workspace_id for update;
  if not found then raise exception 'Baris rekening koran tidak ditemukan.'; end if;
  select * into r from public.accounting_bank_reconciliations where id=sl.reconciliation_id and workspace_id=p_workspace_id for update;
  if r.status<>'draft' then raise exception 'Rekonsiliasi sudah final.'; end if;
  select * into jl from public.journal_lines where id=p_journal_line_id and workspace_id=p_workspace_id;
  if not found then raise exception 'Baris jurnal tidak ditemukan pada workspace ini.'; end if;
  select * into je from public.journal_entries where id=jl.journal_entry_id and workspace_id=p_workspace_id;
  if not found or je.status<>'posted' or je.entry_date not between r.period_start and r.period_end
    or jl.account_id<>r.account_id then
    raise exception 'Kandidat jurnal bukan mutasi terposting pada akun dan periode rekonsiliasi ini.';
  end if;
  -- Bank statements show credits as money-in and debits as money-out;
  -- the book's asset account uses the opposite debit/credit labels.
  if jl.debit<>sl.statement_credit or jl.credit<>sl.statement_debit then
    raise exception 'Nominal mutasi rekening koran tidak sama dengan nominal jurnal.';
  end if;
  update public.accounting_bank_statement_lines set matched_journal_line_id=jl.id
  where id=sl.id and workspace_id=p_workspace_id;
  insert into public.accounting_bank_reconciliation_events(workspace_id,reconciliation_id,event_type,actor_id,details)
  values(p_workspace_id,r.id,'line_matched',auth.uid(),jsonb_build_object('statement_line_id',sl.id,'journal_line_id',jl.id));
exception when unique_violation then
  raise exception 'Mutasi jurnal tersebut sudah dicocokkan dengan baris rekening koran lain.';
end;
$$;

create or replace function public.unmatch_workspace_bank_statement_line(
  p_workspace_id uuid,p_statement_line_id uuid
) returns void language plpgsql security definer set search_path=''
as $$
declare sl public.accounting_bank_statement_lines%rowtype; r public.accounting_bank_reconciliations%rowtype;
begin
  if auth.uid() is null or not public.is_workspace_admin(p_workspace_id) then
    raise exception 'Hanya Owner atau Admin yang dapat membatalkan pencocokan mutasi bank.';
  end if;
  select * into sl from public.accounting_bank_statement_lines where id=p_statement_line_id and workspace_id=p_workspace_id for update;
  if not found then raise exception 'Baris rekening koran tidak ditemukan.'; end if;
  select * into r from public.accounting_bank_reconciliations where id=sl.reconciliation_id and workspace_id=p_workspace_id for update;
  if r.status<>'draft' then raise exception 'Rekonsiliasi sudah final.'; end if;
  update public.accounting_bank_statement_lines set matched_journal_line_id=null
  where id=sl.id and workspace_id=p_workspace_id;
  insert into public.accounting_bank_reconciliation_events(workspace_id,reconciliation_id,event_type,actor_id,details)
  values(p_workspace_id,r.id,'line_unmatched',auth.uid(),jsonb_build_object('statement_line_id',sl.id));
end;
$$;

create or replace function public.finalize_workspace_bank_reconciliation(
  p_workspace_id uuid,p_reconciliation_id uuid
) returns void language plpgsql security definer set search_path=''
as $$
declare r public.accounting_bank_reconciliations%rowtype; v_unmatched_statement bigint; v_unmatched_book bigint;
  v_opening numeric(16,2); v_closing numeric(16,2); v_statement_closing numeric(16,2);
begin
  if auth.uid() is null or not public.is_workspace_admin(p_workspace_id) then
    raise exception 'Hanya Owner atau Admin yang dapat menyelesaikan rekonsiliasi bank.';
  end if;
  select * into r from public.accounting_bank_reconciliations
  where id=p_reconciliation_id and workspace_id=p_workspace_id for update;
  if not found or r.status<>'draft' then raise exception 'Rekonsiliasi tidak ditemukan atau sudah final.'; end if;

  select count(*) into v_unmatched_statement from public.accounting_bank_statement_lines
  where workspace_id=p_workspace_id and reconciliation_id=r.id and matched_journal_line_id is null;
  if v_unmatched_statement>0 then raise exception 'Masih ada % mutasi rekening koran yang belum dicocokkan.',v_unmatched_statement; end if;

  select count(*) into v_unmatched_book
  from public.journal_lines jl join public.journal_entries je
    on je.id=jl.journal_entry_id and je.workspace_id=jl.workspace_id
  where jl.workspace_id=p_workspace_id and jl.account_id=r.account_id
    and je.status='posted' and je.entry_date between r.period_start and r.period_end
    and not exists(select 1 from public.accounting_bank_statement_lines sl
      where sl.workspace_id=p_workspace_id and sl.reconciliation_id=r.id and sl.matched_journal_line_id=jl.id);
  if v_unmatched_book>0 then raise exception 'Masih ada % mutasi buku besar yang belum dicocokkan.',v_unmatched_book; end if;

  select coalesce(sum(jl.debit-jl.credit),0) into v_opening
  from public.journal_lines jl join public.journal_entries je
    on je.id=jl.journal_entry_id and je.workspace_id=jl.workspace_id
  where jl.workspace_id=p_workspace_id and jl.account_id=r.account_id
    and je.status='posted' and je.entry_date<r.period_start;
  select coalesce(sum(jl.debit-jl.credit),0) into v_closing
  from public.journal_lines jl join public.journal_entries je
    on je.id=jl.journal_entry_id and je.workspace_id=jl.workspace_id
  where jl.workspace_id=p_workspace_id and jl.account_id=r.account_id
    and je.status='posted' and je.entry_date<=r.period_end;
  select r.statement_opening_balance+coalesce(sum(statement_credit-statement_debit),0)
    into v_statement_closing
  from public.accounting_bank_statement_lines
  where workspace_id=p_workspace_id and reconciliation_id=r.id;

  if v_opening<>r.statement_opening_balance then
    raise exception 'Saldo awal rekening koran (%) tidak sama dengan saldo awal buku besar (%). Selesaikan periode sebelumnya terlebih dahulu.',
      r.statement_opening_balance,v_opening;
  end if;
  if v_statement_closing<>r.statement_closing_balance then
    raise exception 'Saldo akhir rekening koran (%) tidak cocok dengan mutasi yang dimasukkan (%).',
      r.statement_closing_balance,v_statement_closing;
  end if;
  if v_closing<>r.statement_closing_balance then
    raise exception 'Saldo akhir buku besar (%) tidak sama dengan saldo akhir rekening koran (%).',
      v_closing,r.statement_closing_balance;
  end if;

  update public.accounting_bank_reconciliations
  set status='reconciled',reconciled_by=auth.uid(),reconciled_at=now()
  where id=r.id and workspace_id=p_workspace_id;
  insert into public.accounting_bank_reconciliation_events(workspace_id,reconciliation_id,event_type,actor_id,details)
  values(p_workspace_id,r.id,'reconciled',auth.uid(),jsonb_build_object(
    'statement_lines', (select count(*) from public.accounting_bank_statement_lines where reconciliation_id=r.id),
    'book_opening_balance',v_opening,'book_closing_balance',v_closing));
end;
$$;

-- Only authenticated workspace admins may execute the app workflows.
do $grants$
declare sig text;
begin
  foreach sig in array array[
    'public.create_workspace_accounting_period(uuid,text,date,date,text)',
    'public.close_workspace_accounting_period(uuid,uuid,text)',
    'public.reopen_workspace_accounting_period(uuid,uuid,text)',
    'public.create_workspace_bank_reconciliation(uuid,uuid,date,date,numeric,numeric)',
    'public.add_workspace_bank_statement_line(uuid,uuid,date,text,text,numeric,numeric)',
    'public.get_workspace_bank_reconciliation_candidates(uuid,uuid)',
    'public.match_workspace_bank_statement_line(uuid,uuid,uuid)',
    'public.unmatch_workspace_bank_statement_line(uuid,uuid)',
    'public.finalize_workspace_bank_reconciliation(uuid,uuid)',
    'public.reopen_workspace_bank_reconciliation(uuid,uuid,text)'
  ] loop
    execute format('revoke all on function %s from public,anon',sig);
    execute format('grant execute on function %s to authenticated',sig);
  end loop;
end;
$grants$;

commit;
