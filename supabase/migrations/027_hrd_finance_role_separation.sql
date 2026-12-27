-- MODUDECK POS 027: separate HRD and Finance permissions with salary isolation.
-- HRD can manage employee identity and HR operations, but cannot read compensation.
-- Finance can manage compensation and payroll, but cannot read HR attendance/leave/overtime.
begin;

-- Expand the supported membership roles without granting any new access by default.
alter table public.memberships drop constraint if exists memberships_role_check;
alter table public.memberships
  add constraint memberships_role_check
  check (role in ('owner','admin','hrd','finance','cashier','warehouse'));

-- Role predicates are SECURITY DEFINER to avoid recursive membership RLS checks.
create or replace function public.is_workspace_hrd(target_workspace uuid)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1 from public.memberships m
    where m.workspace_id = target_workspace
      and m.user_id = auth.uid()
      and m.role in ('owner','admin','hrd')
  );
$$;

create or replace function public.is_workspace_finance(target_workspace uuid)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1 from public.memberships m
    where m.workspace_id = target_workspace
      and m.user_id = auth.uid()
      and m.role in ('owner','admin','finance')
  );
$$;

revoke all on function public.is_workspace_hrd(uuid) from public, anon;
revoke all on function public.is_workspace_finance(uuid) from public, anon;
grant execute on function public.is_workspace_hrd(uuid) to authenticated;
grant execute on function public.is_workspace_finance(uuid) to authenticated;

-- Move salary out of the employee master so HRD cannot retrieve it via SELECT *.
create table if not exists public.hr_employee_compensation (
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references public.workspaces(id) on delete cascade,
  employee_id uuid not null,
  base_salary numeric(14,2) not null default 0 check (base_salary >= 0),
  effective_from date not null default current_date,
  effective_to date,
  notes text,
  created_by uuid,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint hr_employee_compensation_employee_workspace_fk
    foreign key (workspace_id, employee_id)
    references public.hr_employees(workspace_id,id) on delete cascade,
  constraint hr_employee_compensation_dates_valid
    check (effective_to is null or effective_to >= effective_from),
  constraint hr_employee_compensation_one_current
    unique (workspace_id, employee_id, effective_from)
);

do $hr_salary_backfill$
begin
  if exists (
    select 1 from information_schema.columns
    where table_schema='public' and table_name='hr_employees' and column_name='base_salary'
  ) then
    execute $sql$
      insert into public.hr_employee_compensation
        (workspace_id, employee_id, base_salary, effective_from)
      select workspace_id, id, base_salary, coalesce(hire_date, current_date)
      from public.hr_employees
      on conflict (workspace_id, employee_id, effective_from) do nothing
    $sql$;
  end if;
end
$hr_salary_backfill$;

alter table public.hr_employees drop column if exists base_salary;

create index if not exists hr_employee_compensation_employee_idx
  on public.hr_employee_compensation(workspace_id, employee_id, effective_from desc);

create or replace function public.set_hr_compensation_updated_at()
returns trigger language plpgsql set search_path = ''
as $$
begin
  new.updated_at := now();
  return new;
end;
$$;
drop trigger if exists set_hr_compensation_updated_at on public.hr_employee_compensation;
create trigger set_hr_compensation_updated_at
before update on public.hr_employee_compensation
for each row execute function public.set_hr_compensation_updated_at();

alter table public.hr_employee_compensation enable row level security;
drop policy if exists "Finance can read employee compensation" on public.hr_employee_compensation;
drop policy if exists "Finance can add employee compensation" on public.hr_employee_compensation;
drop policy if exists "Finance can update employee compensation" on public.hr_employee_compensation;
drop policy if exists "Finance can delete employee compensation" on public.hr_employee_compensation;
create policy "Finance can read employee compensation"
  on public.hr_employee_compensation for select to authenticated
  using (public.is_workspace_finance(workspace_id));
-- Writes are only permitted through set_workspace_employee_compensation(), which
-- closes prior salary ranges and inserts a new effective-dated snapshot atomically.
revoke insert, update, delete on public.hr_employee_compensation from authenticated;
grant select on public.hr_employee_compensation to authenticated;

-- Employee identity and HR operations: Owner/Admin/HRD only.
drop policy if exists "Workspace admins can read HR employees" on public.hr_employees;
drop policy if exists "Workspace admins can add HR employees" on public.hr_employees;
drop policy if exists "Workspace admins can update HR employees" on public.hr_employees;
drop policy if exists "Workspace admins can delete HR employees" on public.hr_employees;
drop policy if exists "HR roles can read HR employees" on public.hr_employees;
drop policy if exists "HR roles can add HR employees" on public.hr_employees;
drop policy if exists "HR roles can update HR employees" on public.hr_employees;
drop policy if exists "HR roles can delete HR employees" on public.hr_employees;
create policy "HR roles can read HR employees"
  on public.hr_employees for select to authenticated
  using (public.is_workspace_hrd(workspace_id));
create policy "HR roles can add HR employees"
  on public.hr_employees for insert to authenticated
  with check (public.is_workspace_hrd(workspace_id));
create policy "HR roles can update HR employees"
  on public.hr_employees for update to authenticated
  using (public.is_workspace_hrd(workspace_id))
  with check (public.is_workspace_hrd(workspace_id));
create policy "HR roles can delete HR employees"
  on public.hr_employees for delete to authenticated
  using (public.is_workspace_hrd(workspace_id));

-- Replace permissive legacy policies so HRD receives HR operations, not Finance.
drop policy if exists "Workspace admins can manage HR attendance" on public.hr_attendance;
drop policy if exists "HR roles can manage HR attendance" on public.hr_attendance;
create policy "HR roles can manage HR attendance"
  on public.hr_attendance for all to authenticated
  using (public.is_workspace_hrd(workspace_id))
  with check (public.is_workspace_hrd(workspace_id));
drop policy if exists "Workspace admins can manage HR leave" on public.hr_leave_requests;
drop policy if exists "HR roles can manage HR leave" on public.hr_leave_requests;
create policy "HR roles can manage HR leave"
  on public.hr_leave_requests for all to authenticated
  using (public.is_workspace_hrd(workspace_id))
  with check (public.is_workspace_hrd(workspace_id));
drop policy if exists "Workspace admins can manage HR overtime" on public.hr_overtime;
drop policy if exists "HR roles can manage HR overtime" on public.hr_overtime;
create policy "HR roles can manage HR overtime"
  on public.hr_overtime for all to authenticated
  using (public.is_workspace_hrd(workspace_id))
  with check (public.is_workspace_hrd(workspace_id));

-- Payroll and its snapshots are Finance/Owner/Admin only.
drop policy if exists "Workspace admins can manage payroll periods" on public.hr_payroll_periods;
drop policy if exists "Finance roles can manage payroll periods" on public.hr_payroll_periods;
create policy "Finance roles can manage payroll periods"
  on public.hr_payroll_periods for all to authenticated
  using (public.is_workspace_finance(workspace_id))
  with check (public.is_workspace_finance(workspace_id));
drop policy if exists "Workspace admins can manage payroll entries" on public.hr_payroll_entries;
drop policy if exists "Finance roles can manage payroll entries" on public.hr_payroll_entries;
create policy "Finance roles can manage payroll entries"
  on public.hr_payroll_entries for all to authenticated
  using (public.is_workspace_finance(workspace_id))
  with check (public.is_workspace_finance(workspace_id));
drop policy if exists "Workspace admins can manage payroll items" on public.hr_payroll_items;
drop policy if exists "Finance roles can manage payroll items" on public.hr_payroll_items;
create policy "Finance roles can manage payroll items"
  on public.hr_payroll_items for all to authenticated
  using (public.is_workspace_finance(workspace_id))
  with check (public.is_workspace_finance(workspace_id));

-- The Owner remains the only role allowed to appoint privileged HRD/Finance/Admin users.
create or replace function public.guard_workspace_membership_changes()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  actor_id uuid;
  actor_role text;
  target_workspace uuid;
  owner_total integer;
begin
  actor_id := auth.uid();

  if actor_id is null and auth.role() = 'service_role' then
    if tg_op = 'DELETE' then return old; end if;
    return new;
  end if;
  if actor_id is null then
    raise exception 'Login diperlukan untuk mengelola anggota workspace.';
  end if;

  if tg_op = 'INSERT' then target_workspace := new.workspace_id;
  else target_workspace := old.workspace_id;
  end if;

  select m.role into actor_role
  from public.memberships m
  where m.workspace_id = target_workspace and m.user_id = actor_id;

  if actor_role is null or actor_role not in ('owner','admin') then
    raise exception 'Hanya Owner atau Admin yang dapat mengelola anggota.';
  end if;

  if tg_op = 'INSERT' then
    if new.role = 'owner' then
      raise exception 'Role Owner tidak dapat diberikan melalui undangan anggota.';
    end if;
    if actor_role = 'admin' and new.role not in ('cashier','warehouse') then
      raise exception 'Admin hanya dapat menambahkan Kasir atau Gudang.';
    end if;
    return new;
  end if;

  if new.workspace_id <> old.workspace_id or new.user_id <> old.user_id then
    raise exception 'Identitas anggota dan workspace tidak dapat diubah.';
  end if;

  if tg_op = 'UPDATE' then
    if actor_role = 'admin' and (old.role not in ('cashier','warehouse') or new.role not in ('cashier','warehouse')) then
      raise exception 'Admin hanya dapat mengubah role Kasir dan Gudang.';
    end if;
    if new.role = 'owner' and old.role <> 'owner' then
      raise exception 'Role Owner tidak dapat diberikan melalui perubahan role.';
    end if;
    if old.role = 'owner' and new.role <> 'owner' then
      select count(*) into owner_total from public.memberships
      where workspace_id = old.workspace_id and role = 'owner';
      if owner_total <= 1 then raise exception 'Workspace harus memiliki minimal satu Owner.'; end if;
    end if;
    return new;
  end if;

  if tg_op = 'DELETE' then
    if actor_role = 'admin' and old.role not in ('cashier','warehouse') then
      raise exception 'Admin tidak dapat menghapus Owner, Admin, HRD, atau Finance.';
    end if;
    if old.role = 'owner' then
      select count(*) into owner_total from public.memberships
      where workspace_id = old.workspace_id and role = 'owner';
      if owner_total <= 1 then raise exception 'Owner terakhir tidak dapat dihapus dari workspace.'; end if;
    end if;
    return old;
  end if;
  return null;
end;
$$;


-- Finance receives a minimal employee directory plus current compensation for payroll.
-- It does not receive employee email, phone, notes, or HR operational records.
create or replace function public.get_workspace_payroll_employees(target_workspace uuid)
returns table (
  employee_id uuid,
  employee_code text,
  full_name text,
  employment_status text,
  base_salary numeric
)
language sql
stable
security definer
set search_path = ''
as $$
  select e.id, e.employee_code, e.full_name, e.employment_status,
         coalesce(c.base_salary, 0)::numeric
  from public.hr_employees e
  left join lateral (
    select ec.base_salary
    from public.hr_employee_compensation ec
    where ec.workspace_id = e.workspace_id
      and ec.employee_id = e.id
      and ec.effective_from <= current_date
      and (ec.effective_to is null or ec.effective_to >= current_date)
    order by ec.effective_from desc, ec.created_at desc
    limit 1
  ) c on true
  where e.workspace_id = target_workspace
    and public.is_workspace_finance(target_workspace)
  order by e.full_name;
$$;
revoke all on function public.get_workspace_payroll_employees(uuid) from public, anon;
grant execute on function public.get_workspace_payroll_employees(uuid) to authenticated;


create or replace function public.set_workspace_employee_compensation(
  target_workspace uuid,
  target_employee uuid,
  p_base_salary numeric,
  p_effective_from date,
  p_notes text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  result_id uuid;
  next_effective_from date;
begin
  if not public.is_workspace_finance(target_workspace) then
    raise exception 'Hanya Owner, Admin, atau Finance yang dapat mengelola kompensasi.';
  end if;
  if p_base_salary is null or p_base_salary < 0 then
    raise exception 'Gaji pokok tidak boleh negatif.';
  end if;
  if p_effective_from is null then
    raise exception 'Tanggal mulai berlaku wajib diisi.';
  end if;
  if not exists (
    select 1 from public.hr_employees e
    where e.workspace_id = target_workspace and e.id = target_employee
  ) then
    raise exception 'Pegawai tidak ditemukan pada workspace ini.';
  end if;

  select min(ec.effective_from) into next_effective_from
  from public.hr_employee_compensation ec
  where ec.workspace_id = target_workspace
    and ec.employee_id = target_employee
    and ec.effective_from > p_effective_from;

  update public.hr_employee_compensation
  set effective_to = p_effective_from - 1
  where workspace_id = target_workspace
    and employee_id = target_employee
    and effective_from < p_effective_from
    and (effective_to is null or effective_to >= p_effective_from);

  insert into public.hr_employee_compensation
    (workspace_id, employee_id, base_salary, effective_from, effective_to, notes, created_by)
  values
    (target_workspace, target_employee, p_base_salary, p_effective_from,
     case when next_effective_from is null then null else next_effective_from - 1 end,
     nullif(trim(coalesce(p_notes, '')), ''), auth.uid())
  on conflict (workspace_id, employee_id, effective_from)
  do update set
    base_salary = excluded.base_salary,
    effective_to = excluded.effective_to,
    notes = excluded.notes,
    created_by = excluded.created_by
  returning id into result_id;

  return result_id;
end;
$$;
revoke all on function public.set_workspace_employee_compensation(uuid,uuid,numeric,date,text) from public, anon;
grant execute on function public.set_workspace_employee_compensation(uuid,uuid,numeric,date,text) to authenticated;

commit;
