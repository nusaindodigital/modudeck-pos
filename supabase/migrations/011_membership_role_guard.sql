-- MODUDECK POS - Migration 011
-- Enforce membership role boundaries even when requests bypass the UI.

begin;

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

  -- Trusted server-side service role operations are handled by Edge Functions.
  if actor_id is null and auth.role() = 'service_role' then
    if tg_op = 'DELETE' then return old; end if;
    return new;
  end if;

  if actor_id is null then
    raise exception 'Login diperlukan untuk mengelola anggota workspace.';
  end if;

  if tg_op = 'INSERT' then
    target_workspace := new.workspace_id;
  else
    target_workspace := old.workspace_id;
  end if;

  select m.role into actor_role
  from public.memberships m
  where m.workspace_id = target_workspace
    and m.user_id = actor_id;

  if actor_role is null or actor_role not in ('owner','admin') then
    raise exception 'Hanya Owner atau Admin yang dapat mengelola anggota.';
  end if;

  if tg_op = 'INSERT' then
    if new.role = 'owner' then
      raise exception 'Role Owner tidak dapat diberikan melalui undangan anggota.';
    end if;
    if new.role = 'admin' and actor_role <> 'owner' then
      raise exception 'Hanya Owner yang dapat menunjuk Admin.';
    end if;
    return new;
  end if;

  if new.workspace_id <> old.workspace_id or new.user_id <> old.user_id then
    raise exception 'Identitas anggota dan workspace tidak dapat diubah.';
  end if;

  if tg_op = 'UPDATE' then
    if actor_role = 'admin' and (old.role in ('owner','admin') or new.role in ('owner','admin')) then
      raise exception 'Admin hanya dapat mengubah role Kasir dan Gudang.';
    end if;
    if new.role = 'owner' and old.role <> 'owner' then
      raise exception 'Role Owner tidak dapat diberikan melalui perubahan role.';
    end if;
    if old.role = 'owner' and new.role <> 'owner' then
      select count(*) into owner_total
      from public.memberships m
      where m.workspace_id = old.workspace_id and m.role = 'owner';
      if owner_total <= 1 then
        raise exception 'Workspace harus memiliki minimal satu Owner.';
      end if;
    end if;
    return new;
  end if;

  if tg_op = 'DELETE' then
    if actor_role = 'admin' and old.role in ('owner','admin') then
      raise exception 'Admin tidak dapat menghapus Owner atau Admin.';
    end if;
    if old.role = 'owner' then
      select count(*) into owner_total
      from public.memberships m
      where m.workspace_id = old.workspace_id and m.role = 'owner';
      if owner_total <= 1 then
        raise exception 'Owner terakhir tidak dapat dihapus dari workspace.';
      end if;
    end if;
    return old;
  end if;

  return null;
end;
$$;

revoke all on function public.guard_workspace_membership_changes() from public, anon, authenticated;

drop trigger if exists guard_workspace_membership_changes on public.memberships;
create trigger guard_workspace_membership_changes
before insert or update or delete on public.memberships
for each row execute function public.guard_workspace_membership_changes();

commit;
