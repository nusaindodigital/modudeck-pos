-- MODUDECK POS 026: tenant-scoped payroll ledger foundation.
-- Payroll is Owner/Admin-only until dedicated HRD/Finance permissions are implemented.
-- No statutory PPh 21, BPJS, THR or overtime formulas are assumed in this foundation.
begin;

create table if not exists public.hr_payroll_periods (
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references public.workspaces(id) on delete cascade,
  period_code text not null,
  period_start date not null,
  period_end date not null,
  status text not null default 'draft'
    check (status in ('draft','review','approved','paid','void')),
  notes text,
  created_by uuid,
  reviewed_by uuid,
  reviewed_at timestamptz,
  approved_by uuid,
  approved_at timestamptz,
  paid_by uuid,
  paid_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint hr_payroll_period_code_unique unique (workspace_id,period_code),
  constraint hr_payroll_period_workspace_id_unique unique (workspace_id,id),
  constraint hr_payroll_period_dates_valid check (period_end >= period_start),
  constraint hr_payroll_review_metadata check ((reviewed_by is null) = (reviewed_at is null)),
  constraint hr_payroll_approval_metadata check ((approved_by is null) = (approved_at is null)),
  constraint hr_payroll_paid_metadata check ((paid_by is null) = (paid_at is null)),
  constraint hr_payroll_status_metadata check (
    (status not in ('approved','paid') or approved_at is not null)
    and (status <> 'paid' or paid_at is not null)
  )
);
create index if not exists hr_payroll_periods_workspace_status_idx
  on public.hr_payroll_periods(workspace_id,status,period_start desc);

create table if not exists public.hr_payroll_entries (
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references public.workspaces(id) on delete cascade,
  payroll_period_id uuid not null,
  employee_id uuid not null,
  employee_code_snapshot text not null,
  employee_name_snapshot text not null,
  base_salary_snapshot numeric(14,2) not null default 0 check (base_salary_snapshot >= 0),
  gross_amount numeric(14,2) not null default 0 check (gross_amount >= 0),
  deduction_amount numeric(14,2) not null default 0 check (deduction_amount >= 0),
  net_amount numeric(14,2) not null default 0 check (net_amount >= 0),
  calculation_status text not null default 'manual_draft'
    check (calculation_status in ('manual_draft','calculated','reviewed','approved','paid','void')),
  calculation_notes text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint hr_payroll_entry_period_employee_unique unique (payroll_period_id,employee_id),
  constraint hr_payroll_entry_workspace_id_unique unique (workspace_id,id),
  constraint hr_payroll_entry_period_workspace_fk foreign key (workspace_id,payroll_period_id)
    references public.hr_payroll_periods(workspace_id,id) on delete cascade,
  constraint hr_payroll_entry_employee_workspace_fk foreign key (workspace_id,employee_id)
    references public.hr_employees(workspace_id,id) on delete restrict,
  constraint hr_payroll_net_matches_components check (net_amount = gross_amount - deduction_amount),
  constraint hr_payroll_employee_snapshot_nonempty check (
    length(trim(employee_code_snapshot)) > 0 and length(trim(employee_name_snapshot)) > 0
  )
);
create index if not exists hr_payroll_entries_workspace_employee_idx
  on public.hr_payroll_entries(workspace_id,employee_id);

create table if not exists public.hr_payroll_items (
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references public.workspaces(id) on delete cascade,
  payroll_entry_id uuid not null,
  item_type text not null check (item_type in ('earning','deduction')),
  item_code text not null,
  item_label text not null,
  amount numeric(14,2) not null check (amount > 0),
  source text not null default 'manual' check (source in ('manual','attendance','overtime','statutory','system')),
  notes text,
  created_at timestamptz not null default now(),
  constraint hr_payroll_item_entry_workspace_fk foreign key (workspace_id,payroll_entry_id)
    references public.hr_payroll_entries(workspace_id,id) on delete cascade,
  constraint hr_payroll_item_code_nonempty check (length(trim(item_code)) > 0),
  constraint hr_payroll_item_label_nonempty check (length(trim(item_label)) > 0)
);
create index if not exists hr_payroll_items_entry_idx
  on public.hr_payroll_items(workspace_id,payroll_entry_id);

create or replace function public.set_hr_payroll_updated_at()
returns trigger language plpgsql set search_path = ''
as $$
begin
  new.updated_at := now();
  return new;
end;
$$;
drop trigger if exists set_hr_payroll_period_updated_at on public.hr_payroll_periods;
create trigger set_hr_payroll_period_updated_at before update on public.hr_payroll_periods
for each row execute function public.set_hr_payroll_updated_at();
drop trigger if exists set_hr_payroll_entry_updated_at on public.hr_payroll_entries;
create trigger set_hr_payroll_entry_updated_at before update on public.hr_payroll_entries
for each row execute function public.set_hr_payroll_updated_at();

alter table public.hr_payroll_periods enable row level security;
alter table public.hr_payroll_entries enable row level security;
alter table public.hr_payroll_items enable row level security;

drop policy if exists "Workspace admins can manage payroll periods" on public.hr_payroll_periods;
create policy "Workspace admins can manage payroll periods" on public.hr_payroll_periods
  for all to authenticated using (public.is_workspace_admin(workspace_id))
  with check (public.is_workspace_admin(workspace_id));
drop policy if exists "Workspace admins can manage payroll entries" on public.hr_payroll_entries;
create policy "Workspace admins can manage payroll entries" on public.hr_payroll_entries
  for all to authenticated using (public.is_workspace_admin(workspace_id))
  with check (public.is_workspace_admin(workspace_id));
drop policy if exists "Workspace admins can manage payroll items" on public.hr_payroll_items;
create policy "Workspace admins can manage payroll items" on public.hr_payroll_items
  for all to authenticated using (public.is_workspace_admin(workspace_id))
  with check (public.is_workspace_admin(workspace_id));

grant select,insert,update,delete on public.hr_payroll_periods to authenticated;
grant select,insert,update,delete on public.hr_payroll_entries to authenticated;
grant select,insert,update,delete on public.hr_payroll_items to authenticated;

commit;
