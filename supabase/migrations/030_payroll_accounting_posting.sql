-- MODUDECK POS 030: configurable payroll account mapping and balanced posting.
-- Payroll component codes are mapped explicitly; no tax/BPJS/THR formulas or assumptions are added.
begin;

insert into public.chart_of_accounts(workspace_id,code,name,account_type,normal_balance,is_system)
select id,'2002','Utang Gaji / Payroll Payable','liability','credit',true
from public.workspaces
on conflict(workspace_id,code) do nothing;

create table if not exists public.accounting_payroll_settings (
  workspace_id uuid primary key references public.workspaces(id) on delete cascade,
  payroll_payable_account_id uuid not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  foreign key (payroll_payable_account_id,workspace_id)
    references public.chart_of_accounts(id,workspace_id)
);

create table if not exists public.accounting_payroll_mappings (
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references public.workspaces(id) on delete cascade,
  item_type text not null check (item_type in ('earning','deduction')),
  item_code text not null check (length(trim(item_code)) between 1 and 120),
  account_id uuid not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint accounting_payroll_mapping_unique unique(workspace_id,item_type,item_code),
  foreign key (account_id,workspace_id)
    references public.chart_of_accounts(id,workspace_id)
);

alter table public.accounting_payroll_settings enable row level security;
alter table public.accounting_payroll_mappings enable row level security;

drop policy if exists "Workspace admins manage payroll accounting settings" on public.accounting_payroll_settings;
create policy "Workspace admins manage payroll accounting settings"
  on public.accounting_payroll_settings for all to authenticated
  using (public.is_workspace_admin(workspace_id))
  with check (public.is_workspace_admin(workspace_id));

drop policy if exists "Workspace admins manage payroll account mappings" on public.accounting_payroll_mappings;
create policy "Workspace admins manage payroll account mappings"
  on public.accounting_payroll_mappings for all to authenticated
  using (public.is_workspace_admin(workspace_id))
  with check (public.is_workspace_admin(workspace_id));

grant select,insert,update,delete on public.accounting_payroll_settings to authenticated;
grant select,insert,update,delete on public.accounting_payroll_mappings to authenticated;

create or replace function public.guard_accounting_payroll_setting()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  account_type_value text;
  active_value boolean;
begin
  select account_type,is_active into account_type_value,active_value
  from public.chart_of_accounts
  where id=new.payroll_payable_account_id and workspace_id=new.workspace_id;
  if not found or account_type_value <> 'liability' or not active_value then
    raise exception 'Akun utang gaji harus berupa akun kewajiban yang aktif pada workspace ini.';
  end if;
  new.updated_at := now();
  return new;
end;
$$;

drop trigger if exists accounting_payroll_setting_guard on public.accounting_payroll_settings;
create trigger accounting_payroll_setting_guard
before insert or update on public.accounting_payroll_settings
for each row execute function public.guard_accounting_payroll_setting();

create or replace function public.guard_accounting_payroll_mapping()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  account_type_value text;
  active_value boolean;
begin
  new.item_code := upper(trim(new.item_code));
  select account_type,is_active into account_type_value,active_value
  from public.chart_of_accounts
  where id=new.account_id and workspace_id=new.workspace_id;
  if not found or not active_value then
    raise exception 'Akun pemetaan payroll harus aktif dan berada pada workspace yang sama.';
  end if;
  if new.item_type='earning' and account_type_value <> 'expense' then
    raise exception 'Komponen penghasilan harus dipetakan ke akun beban.';
  end if;
  if new.item_type='deduction' and account_type_value not in ('asset','liability') then
    raise exception 'Komponen potongan harus dipetakan ke akun aset/piutang atau kewajiban.';
  end if;
  new.updated_at := now();
  return new;
end;
$$;

drop trigger if exists accounting_payroll_mapping_guard on public.accounting_payroll_mappings;
create trigger accounting_payroll_mapping_guard
before insert or update on public.accounting_payroll_mappings
for each row execute function public.guard_accounting_payroll_mapping();

revoke all on function public.guard_accounting_payroll_setting() from public,anon,authenticated;
revoke all on function public.guard_accounting_payroll_mapping() from public,anon,authenticated;

-- Default only the net payroll payable account and the ordinary base salary expense.
-- Other earnings and every deduction code require an explicit Owner/Admin mapping.
insert into public.accounting_payroll_settings(workspace_id,payroll_payable_account_id)
select w.id,coa.id
from public.workspaces w
join public.chart_of_accounts coa
  on coa.workspace_id=w.id and coa.code='2002'
  and coa.account_type='liability' and coa.is_active
on conflict(workspace_id) do nothing;

insert into public.accounting_payroll_mappings(workspace_id,item_type,item_code,account_id)
select w.id,'earning','BASE',coa.id
from public.workspaces w
join public.chart_of_accounts coa
  on coa.workspace_id=w.id and coa.code='5003'
  and coa.account_type='expense' and coa.is_active
on conflict(workspace_id,item_type,item_code) do nothing;

create or replace function public.seed_workspace_payroll_accounting()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  payable_id uuid;
  salary_expense_id uuid;
begin
  insert into public.chart_of_accounts(workspace_id,code,name,account_type,normal_balance,is_system)
  values(new.id,'2002','Utang Gaji / Payroll Payable','liability','credit',true)
  on conflict(workspace_id,code) do nothing;
  insert into public.chart_of_accounts(workspace_id,code,name,account_type,normal_balance,is_system)
  values(new.id,'5003','Beban Gaji','expense','debit',true)
  on conflict(workspace_id,code) do nothing;

  select id into payable_id from public.chart_of_accounts
  where workspace_id=new.id and code='2002' and account_type='liability' and is_active;
  select id into salary_expense_id from public.chart_of_accounts
  where workspace_id=new.id and code='5003' and account_type='expense' and is_active;

  if payable_id is not null then
    insert into public.accounting_payroll_settings(workspace_id,payroll_payable_account_id)
    values(new.id,payable_id) on conflict(workspace_id) do nothing;
  end if;
  if salary_expense_id is not null then
    insert into public.accounting_payroll_mappings(workspace_id,item_type,item_code,account_id)
    values(new.id,'earning','BASE',salary_expense_id)
    on conflict(workspace_id,item_type,item_code) do nothing;
  end if;
  return new;
end;
$$;

drop trigger if exists seed_workspace_payroll_accounting_after_coa on public.workspaces;
create trigger seed_workspace_payroll_accounting_after_coa
after insert on public.workspaces
for each row execute function public.seed_workspace_payroll_accounting();

alter table public.hr_payroll_periods
  add column if not exists journal_entry_id uuid;

do $payroll_journal_fk$
begin
  if not exists (
    select 1 from pg_constraint
    where conrelid='public.hr_payroll_periods'::regclass
      and conname='hr_payroll_period_journal_workspace_fk'
  ) then
    alter table public.hr_payroll_periods
      add constraint hr_payroll_period_journal_workspace_fk
      foreign key (journal_entry_id,workspace_id)
      references public.journal_entries(id,workspace_id);
  end if;
end
$payroll_journal_fk$;

create or replace function public.post_workspace_payroll_journal(
  target_workspace uuid,
  target_period uuid
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  period_row public.hr_payroll_periods%rowtype;
  settings_row public.accounting_payroll_settings%rowtype;
  journal_id uuid;
  entry_count integer;
  gross_total numeric(14,2);
  deduction_total numeric(14,2);
  net_total numeric(14,2);
  unmapped_count integer;
  debit_total numeric(16,2);
  credit_total numeric(16,2);
  entry_number text;
begin
  if auth.uid() is null or not public.is_workspace_admin(target_workspace) then
    raise exception 'Hanya Owner atau Admin yang dapat memposting jurnal payroll.';
  end if;

  select * into period_row
  from public.hr_payroll_periods
  where workspace_id=target_workspace and id=target_period
  for update;
  if not found then raise exception 'Periode payroll tidak ditemukan.'; end if;

  if period_row.journal_entry_id is not null then
    return period_row.journal_entry_id;
  end if;
  select id into journal_id from public.journal_entries
  where workspace_id=target_workspace and source_type='payroll' and source_id=target_period;
  if found then return journal_id; end if;

  if period_row.status <> 'approved' then
    raise exception 'Jurnal payroll hanya dapat dibuat dari periode yang sudah disetujui.';
  end if;

  select * into settings_row
  from public.accounting_payroll_settings
  where workspace_id=target_workspace;
  if not found then
    raise exception 'Pengaturan akun utang gaji belum tersedia. Lengkapi pemetaan akuntansi payroll.';
  end if;
  if not exists (
    select 1 from public.chart_of_accounts
    where id=settings_row.payroll_payable_account_id and workspace_id=target_workspace
      and account_type='liability' and is_active
  ) then
    raise exception 'Akun utang gaji tidak aktif atau bukan akun kewajiban.';
  end if;

  select count(*),coalesce(sum(gross_amount),0),coalesce(sum(deduction_amount),0),coalesce(sum(net_amount),0)
  into entry_count,gross_total,deduction_total,net_total
  from public.hr_payroll_entries
  where workspace_id=target_workspace and payroll_period_id=target_period;

  if entry_count=0 or entry_count<>period_row.reviewed_entry_count
     or gross_total<>period_row.reviewed_gross_amount
     or deduction_total<>period_row.reviewed_deduction_amount
     or net_total<>period_row.reviewed_net_amount
     or net_total<>gross_total-deduction_total then
    raise exception 'Snapshot payroll tidak cocok dengan rincian yang disetujui. Jurnal tidak dibuat.';
  end if;
  if gross_total<=0 then
    raise exception 'Total penghasilan payroll harus lebih dari nol untuk dibuatkan jurnal.';
  end if;

  select count(*) into unmapped_count
  from public.hr_payroll_items i
  join public.hr_payroll_entries e
    on e.workspace_id=i.workspace_id and e.id=i.payroll_entry_id
  left join public.accounting_payroll_mappings m
    on m.workspace_id=i.workspace_id and m.item_type=i.item_type and m.item_code=upper(trim(i.item_code))
  where e.workspace_id=target_workspace and e.payroll_period_id=target_period
    and m.id is null;
  if unmapped_count>0 then
    raise exception 'Ada % komponen payroll yang belum dipetakan ke akun. Lengkapi pemetaan setiap kode komponen terlebih dahulu.',unmapped_count;
  end if;
  if exists (
    select 1
    from public.hr_payroll_items i
    join public.hr_payroll_entries e
      on e.workspace_id=i.workspace_id and e.id=i.payroll_entry_id
    join public.accounting_payroll_mappings m
      on m.workspace_id=i.workspace_id and m.item_type=i.item_type and m.item_code=upper(trim(i.item_code))
    join public.chart_of_accounts coa
      on coa.id=m.account_id and coa.workspace_id=m.workspace_id
    where e.workspace_id=target_workspace and e.payroll_period_id=target_period
      and (
        not coa.is_active
        or (i.item_type='earning' and coa.account_type<>'expense')
        or (i.item_type='deduction' and coa.account_type not in ('asset','liability'))
      )
  ) then
    raise exception 'Ada pemetaan payroll yang tidak aktif atau jenis akunnya tidak sesuai. Periksa konfigurasi akun.';
  end if;

  entry_number := 'JU-PAY-' ||
    to_char((now() at time zone 'Asia/Jakarta')::date,'YYMMDD') || '-' ||
    upper(substr(replace(gen_random_uuid()::text,'-',''),1,6));

  insert into public.journal_entries(
    workspace_id,entry_no,entry_date,description,source_type,source_id,status,created_by,posted_at
  )
  values(
    target_workspace,entry_number,(now() at time zone 'Asia/Jakarta')::date,
    'Payroll '||period_row.period_code,'payroll',target_period,'posted',auth.uid(),now()
  )
  returning id into journal_id;

  insert into public.journal_lines(workspace_id,journal_entry_id,account_id,description,debit,credit)
  select target_workspace,journal_id,m.account_id,'Beban payroll - '||coa.name,sum(i.amount),0
  from public.hr_payroll_items i
  join public.hr_payroll_entries e
    on e.workspace_id=i.workspace_id and e.id=i.payroll_entry_id
  join public.accounting_payroll_mappings m
    on m.workspace_id=i.workspace_id and m.item_type=i.item_type and m.item_code=upper(trim(i.item_code))
  join public.chart_of_accounts coa
    on coa.id=m.account_id and coa.workspace_id=m.workspace_id
  where e.workspace_id=target_workspace and e.payroll_period_id=target_period
    and i.item_type='earning'
  group by m.account_id,coa.name;

  insert into public.journal_lines(workspace_id,journal_entry_id,account_id,description,debit,credit)
  select target_workspace,journal_id,m.account_id,'Potongan payroll - '||coa.name,0,sum(i.amount)
  from public.hr_payroll_items i
  join public.hr_payroll_entries e
    on e.workspace_id=i.workspace_id and e.id=i.payroll_entry_id
  join public.accounting_payroll_mappings m
    on m.workspace_id=i.workspace_id and m.item_type=i.item_type and m.item_code=upper(trim(i.item_code))
  join public.chart_of_accounts coa
    on coa.id=m.account_id and coa.workspace_id=m.workspace_id
  where e.workspace_id=target_workspace and e.payroll_period_id=target_period
    and i.item_type='deduction'
  group by m.account_id,coa.name;

  if net_total>0 then
    insert into public.journal_lines(workspace_id,journal_entry_id,account_id,description,debit,credit)
    values(target_workspace,journal_id,settings_row.payroll_payable_account_id,
      'Utang gaji bersih - '||period_row.period_code,0,net_total);
  end if;

  select coalesce(sum(debit),0),coalesce(sum(credit),0)
  into debit_total,credit_total
  from public.journal_lines
  where workspace_id=target_workspace and journal_entry_id=journal_id;

  if debit_total<=0 or debit_total<>credit_total then
    raise exception 'Jurnal payroll tidak seimbang (debit %, kredit %). Posting dibatalkan.',debit_total,credit_total;
  end if;

  return journal_id;
end;
$$;

revoke all on function public.post_workspace_payroll_journal(uuid,uuid) from public,anon,authenticated;

create or replace function public.mark_workspace_payroll_period_paid(target_workspace uuid, target_period uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  period_row public.hr_payroll_periods%rowtype;
  journal_id uuid;
begin
  if auth.uid() is null or not public.is_workspace_admin(target_workspace) then
    raise exception 'Pencatatan pembayaran payroll hanya dapat dilakukan Owner atau Admin.';
  end if;

  select * into period_row
  from public.hr_payroll_periods
  where workspace_id=target_workspace and id=target_period
  for update;
  if not found then raise exception 'Periode payroll tidak ditemukan.'; end if;

  if period_row.status='paid' and period_row.journal_entry_id is not null then
    return;
  end if;
  if period_row.status <> 'approved' then
    raise exception 'Payroll harus disetujui sebelum ditandai dibayar.';
  end if;
  if period_row.approved_by=auth.uid() then
    raise exception 'Penyetuju payroll tidak boleh menjadi pencatat pembayaran payroll yang sama.';
  end if;

  journal_id := public.post_workspace_payroll_journal(target_workspace,target_period);

  update public.hr_payroll_periods
  set status='paid',paid_by=auth.uid(),paid_at=now(),journal_entry_id=journal_id
  where workspace_id=target_workspace and id=target_period;

  insert into public.hr_payroll_audit_log(
    workspace_id,payroll_period_id,event_type,from_status,to_status,actor_id,details
  )
  values(
    target_workspace,target_period,'paid','approved','paid',auth.uid(),
    jsonb_build_object('entry_count',period_row.reviewed_entry_count,
      'gross_amount',period_row.reviewed_gross_amount,
      'deduction_amount',period_row.reviewed_deduction_amount,
      'net_amount',period_row.reviewed_net_amount,
      'journal_entry_id',journal_id)
  );
end;
$$;

revoke all on function public.mark_workspace_payroll_period_paid(uuid,uuid) from public,anon;
grant execute on function public.mark_workspace_payroll_period_paid(uuid,uuid) to authenticated;

commit;
