-- MODUDECK POS - Migration 009
-- Append-only workspace activity audit for core operational tables.
-- Captures authenticated actor, operation, record identity and before/after values.

begin;

create table if not exists public.activity_audit_log (
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references public.workspaces(id) on delete cascade,
  table_name text not null check (table_name in ('products','sales','expenses','cash_shifts','memberships')),
  record_id uuid not null,
  action text not null check (action in ('INSERT','UPDATE','DELETE')),
  actor_id uuid references auth.users(id) on delete set null,
  occurred_at timestamptz not null default now(),
  old_data jsonb,
  new_data jsonb
);

create index if not exists activity_audit_workspace_time_idx
  on public.activity_audit_log(workspace_id, occurred_at desc);
create index if not exists activity_audit_record_idx
  on public.activity_audit_log(table_name, record_id, occurred_at desc);
create index if not exists activity_audit_actor_time_idx
  on public.activity_audit_log(actor_id, occurred_at desc);

alter table public.activity_audit_log enable row level security;
drop policy if exists "Workspace admins can read activity audit" on public.activity_audit_log;
create policy "Workspace admins can read activity audit"
  on public.activity_audit_log
  for select to authenticated
  using (public.is_workspace_admin(workspace_id));

grant select on public.activity_audit_log to authenticated;
revoke insert, update, delete, truncate, references, trigger
  on public.activity_audit_log from public, anon, authenticated;

create or replace function public.capture_workspace_activity()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  old_row jsonb;
  new_row jsonb;
  row_data jsonb;
  target_workspace uuid;
  target_id uuid;
  event_action text;
begin
  if tg_op = 'INSERT' then
    new_row := to_jsonb(new);
    row_data := new_row;
    event_action := 'INSERT';
  elsif tg_op = 'UPDATE' then
    old_row := to_jsonb(old);
    new_row := to_jsonb(new);
    if old_row = new_row then
      return new;
    end if;
    row_data := new_row;
    event_action := 'UPDATE';
  else
    old_row := to_jsonb(old);
    row_data := old_row;
    event_action := 'DELETE';
  end if;

  target_workspace := nullif(row_data ->> 'workspace_id','')::uuid;
  target_id := nullif(row_data ->> 'id','')::uuid;

  if target_workspace is null or target_id is null then
    raise exception 'Audit event missing workspace or record identity for table %', tg_table_name;
  end if;

  insert into public.activity_audit_log (
    workspace_id, table_name, record_id, action, actor_id, old_data, new_data
  ) values (
    target_workspace,
    tg_table_name,
    target_id,
    event_action,
    auth.uid(),
    case when tg_op in ('UPDATE','DELETE') then old_row else null end,
    case when tg_op in ('INSERT','UPDATE') then new_row else null end
  );

  if tg_op = 'DELETE' then return old; end if;
  return new;
end;
$$;

revoke all on function public.capture_workspace_activity() from public, anon, authenticated;

drop trigger if exists products_activity_audit on public.products;
create trigger products_activity_audit
after insert or update or delete on public.products
for each row execute function public.capture_workspace_activity();

drop trigger if exists sales_activity_audit on public.sales;
create trigger sales_activity_audit
after insert or update or delete on public.sales
for each row execute function public.capture_workspace_activity();

drop trigger if exists expenses_activity_audit on public.expenses;
create trigger expenses_activity_audit
after insert or update or delete on public.expenses
for each row execute function public.capture_workspace_activity();

drop trigger if exists cash_shifts_activity_audit on public.cash_shifts;
create trigger cash_shifts_activity_audit
after insert or update or delete on public.cash_shifts
for each row execute function public.capture_workspace_activity();

drop trigger if exists memberships_activity_audit on public.memberships;
create trigger memberships_activity_audit
after insert or update or delete on public.memberships
for each row execute function public.capture_workspace_activity();

comment on table public.activity_audit_log is
  'Append-only audit history for core MODUDECK workspace operations. Visible only to workspace owners/admins.';

commit;
