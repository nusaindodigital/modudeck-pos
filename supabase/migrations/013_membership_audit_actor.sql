-- MODUDECK POS - Migration 013
-- Preserve the verified initiating user for service-role membership writes.
-- Membership audit events are written explicitly by the trusted Edge Function.

begin;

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
  actor_user_id uuid;
begin
  -- Edge Functions use service_role, where auth.uid() is NULL.
  -- They write the membership audit row with the already verified caller ID.
  if tg_table_name = 'memberships' and auth.uid() is null then
    if tg_op = 'DELETE' then return old; end if;
    return new;
  end if;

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

  actor_user_id := auth.uid();

  insert into public.activity_audit_log (
    workspace_id, table_name, record_id, action, actor_id, old_data, new_data
  ) values (
    target_workspace,
    tg_table_name,
    target_id,
    event_action,
    actor_user_id,
    case when tg_op in ('UPDATE','DELETE') then old_row else null end,
    case when tg_op in ('INSERT','UPDATE') then new_row else null end
  );

  if tg_op = 'DELETE' then return old; end if;
  return new;
end;
$$;

grant insert on public.activity_audit_log to service_role;

commit;
