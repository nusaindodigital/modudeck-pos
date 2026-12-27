-- MODUDECK POS 024: tenant-scoped HR employee master.
-- Salary and employee PII are visible only to workspace owners/admins.
begin;

create table if not exists public.hr_employees (
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references public.workspaces(id) on delete cascade,
  employee_code text not null,
  full_name text not null,
  email text,
  phone text,
  department text,
  position text,
  employment_status text not null default 'active'
    check (employment_status in ('active','inactive','resigned')),
  hire_date date,
  base_salary numeric(14,2) not null default 0 check (base_salary >= 0),
  notes text,
  created_by uuid,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint hr_employees_code_unique unique (workspace_id, employee_code),
  constraint hr_employees_name_nonempty check (length(trim(full_name)) > 0),
  constraint hr_employees_code_nonempty check (length(trim(employee_code)) > 0)
);

create index if not exists hr_employees_workspace_status_idx
  on public.hr_employees(workspace_id, employment_status, full_name);

create or replace function public.set_hr_employee_updated_at()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  new.updated_at := now();
  return new;
end;
$$;

drop trigger if exists set_hr_employee_updated_at on public.hr_employees;
create trigger set_hr_employee_updated_at
before update on public.hr_employees
for each row execute function public.set_hr_employee_updated_at();

alter table public.hr_employees enable row level security;

drop policy if exists "Workspace admins can read HR employees" on public.hr_employees;
create policy "Workspace admins can read HR employees"
  on public.hr_employees for select to authenticated
  using (public.is_workspace_admin(workspace_id));

drop policy if exists "Workspace admins can add HR employees" on public.hr_employees;
create policy "Workspace admins can add HR employees"
  on public.hr_employees for insert to authenticated
  with check (public.is_workspace_admin(workspace_id));

drop policy if exists "Workspace admins can update HR employees" on public.hr_employees;
create policy "Workspace admins can update HR employees"
  on public.hr_employees for update to authenticated
  using (public.is_workspace_admin(workspace_id))
  with check (public.is_workspace_admin(workspace_id));

drop policy if exists "Workspace admins can delete HR employees" on public.hr_employees;
create policy "Workspace admins can delete HR employees"
  on public.hr_employees for delete to authenticated
  using (public.is_workspace_admin(workspace_id));

grant select, insert, update, delete on public.hr_employees to authenticated;

commit;
