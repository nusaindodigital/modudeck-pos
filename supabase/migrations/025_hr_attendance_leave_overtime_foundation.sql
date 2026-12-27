-- MODUDECK POS 025: tenant-scoped HR attendance, leave and overtime foundations.
-- Owner/admin-only until dedicated HRD and approval roles are introduced.
begin;

-- The composite FK below requires a unique key on (workspace_id,id).
-- Earlier executions may already have created it. Check the actual key columns,
-- not merely the constraint name, so this migration is safe to re-run.
do $hr_employee_workspace_key$
declare
  v_workspace_attnum smallint;
  v_employee_id_attnum smallint;
  v_has_key boolean;
begin
  select attnum into v_workspace_attnum
  from pg_attribute
  where attrelid = 'public.hr_employees'::regclass
    and attname = 'workspace_id' and not attisdropped;

  select attnum into v_employee_id_attnum
  from pg_attribute
  where attrelid = 'public.hr_employees'::regclass
    and attname = 'id' and not attisdropped;

  if v_workspace_attnum is null or v_employee_id_attnum is null then
    raise exception 'HR employee table is missing workspace_id or id.';
  end if;

  select exists (
    select 1
    from pg_constraint c
    where c.conrelid = 'public.hr_employees'::regclass
      and c.contype = 'u'
      and c.conkey = array[v_workspace_attnum, v_employee_id_attnum]::smallint[]
  ) into v_has_key;

  if not v_has_key then
    if exists (
      select 1 from pg_constraint
      where conrelid = 'public.hr_employees'::regclass
        and conname = 'hr_employees_workspace_id_unique'
    ) then
      raise exception 'Constraint hr_employees_workspace_id_unique exists with an unexpected definition.';
    end if;

    alter table public.hr_employees
      add constraint hr_employees_workspace_id_unique unique (workspace_id,id);
  end if;
end
$hr_employee_workspace_key$;

create table if not exists public.hr_attendance (
 id uuid primary key default gen_random_uuid(),
 workspace_id uuid not null references public.workspaces(id) on delete cascade,
 employee_id uuid not null,
 attendance_date date not null,
 status text not null default 'present' check (status in ('present','late','absent','sick','permission','leave')),
 check_in_at timestamptz, check_out_at timestamptz, note text, recorded_by uuid,
 created_at timestamptz not null default now(), updated_at timestamptz not null default now(),
 constraint hr_attendance_employee_workspace_fk foreign key (workspace_id,employee_id) references public.hr_employees(workspace_id,id) on delete cascade,
 constraint hr_attendance_one_per_day unique (workspace_id,employee_id,attendance_date),
 constraint hr_attendance_checkout_after_checkin check (check_out_at is null or check_in_at is null or check_out_at >= check_in_at)
);
create index if not exists hr_attendance_workspace_date_idx on public.hr_attendance(workspace_id,attendance_date desc);
create index if not exists hr_attendance_employee_date_idx on public.hr_attendance(employee_id,attendance_date desc);
create table if not exists public.hr_leave_requests (
 id uuid primary key default gen_random_uuid(),
 workspace_id uuid not null references public.workspaces(id) on delete cascade,
 employee_id uuid not null,
 leave_type text not null check (leave_type in ('annual','sick','permission','unpaid','other')),
 start_date date not null, end_date date not null, reason text not null,
 status text not null default 'pending' check (status in ('pending','approved','rejected','cancelled')),
 requested_by uuid, decided_by uuid, decided_at timestamptz, decision_note text,
 created_at timestamptz not null default now(), updated_at timestamptz not null default now(),
 constraint hr_leave_employee_workspace_fk foreign key (workspace_id,employee_id) references public.hr_employees(workspace_id,id) on delete cascade,
 constraint hr_leave_dates_valid check (end_date >= start_date),
 constraint hr_leave_reason_nonempty check (length(trim(reason)) > 0)
);
create index if not exists hr_leave_workspace_status_idx on public.hr_leave_requests(workspace_id,status,start_date);
create index if not exists hr_leave_employee_dates_idx on public.hr_leave_requests(employee_id,start_date,end_date);
create table if not exists public.hr_overtime (
 id uuid primary key default gen_random_uuid(),
 workspace_id uuid not null references public.workspaces(id) on delete cascade,
 employee_id uuid not null,
 overtime_date date not null, start_at timestamptz not null, end_at timestamptz not null,
 minutes integer not null check (minutes > 0 and minutes <= 1440), reason text not null,
 status text not null default 'pending' check (status in ('pending','approved','rejected','cancelled')),
 requested_by uuid, decided_by uuid, decided_at timestamptz, decision_note text,
 created_at timestamptz not null default now(), updated_at timestamptz not null default now(),
 constraint hr_overtime_employee_workspace_fk foreign key (workspace_id,employee_id) references public.hr_employees(workspace_id,id) on delete cascade,
 constraint hr_overtime_time_valid check (end_at > start_at),
 constraint hr_overtime_reason_nonempty check (length(trim(reason)) > 0)
);
create index if not exists hr_overtime_workspace_status_idx on public.hr_overtime(workspace_id,status,overtime_date desc);
create index if not exists hr_overtime_employee_date_idx on public.hr_overtime(employee_id,overtime_date desc);
create or replace function public.set_hr_record_updated_at()
returns trigger language plpgsql set search_path = '' as $$
begin new.updated_at := now(); return new; end;
$$;
drop trigger if exists set_hr_attendance_updated_at on public.hr_attendance;
create trigger set_hr_attendance_updated_at before update on public.hr_attendance for each row execute function public.set_hr_record_updated_at();
drop trigger if exists set_hr_leave_updated_at on public.hr_leave_requests;
create trigger set_hr_leave_updated_at before update on public.hr_leave_requests for each row execute function public.set_hr_record_updated_at();
drop trigger if exists set_hr_overtime_updated_at on public.hr_overtime;
create trigger set_hr_overtime_updated_at before update on public.hr_overtime for each row execute function public.set_hr_record_updated_at();
alter table public.hr_attendance enable row level security;
alter table public.hr_leave_requests enable row level security;
alter table public.hr_overtime enable row level security;
drop policy if exists "Workspace admins can manage HR attendance" on public.hr_attendance;
create policy "Workspace admins can manage HR attendance" on public.hr_attendance for all to authenticated using (public.is_workspace_admin(workspace_id)) with check (public.is_workspace_admin(workspace_id));
drop policy if exists "Workspace admins can manage HR leave" on public.hr_leave_requests;
create policy "Workspace admins can manage HR leave" on public.hr_leave_requests for all to authenticated using (public.is_workspace_admin(workspace_id)) with check (public.is_workspace_admin(workspace_id));
drop policy if exists "Workspace admins can manage HR overtime" on public.hr_overtime;
create policy "Workspace admins can manage HR overtime" on public.hr_overtime for all to authenticated using (public.is_workspace_admin(workspace_id)) with check (public.is_workspace_admin(workspace_id));
grant select,insert,update,delete on public.hr_attendance to authenticated;
grant select,insert,update,delete on public.hr_leave_requests to authenticated;
grant select,insert,update,delete on public.hr_overtime to authenticated;
commit;
