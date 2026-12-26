-- Allow only workspace owners to rename their workspace.
begin;
create or replace function public.is_workspace_owner(target_workspace_id uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1
    from public.memberships m
    where m.workspace_id = target_workspace_id
      and m.user_id = auth.uid()
      and m.role = 'owner'
  );
$$;
revoke all on function public.is_workspace_owner(uuid) from public;
grant execute on function public.is_workspace_owner(uuid) to authenticated;
alter table public.workspaces enable row level security;
drop policy if exists "Workspace owners can rename workspace" on public.workspaces;
create policy "Workspace owners can rename workspace"
on public.workspaces
for update
to authenticated
using (public.is_workspace_owner(id))
with check (public.is_workspace_owner(id));
grant update (name) on public.workspaces to authenticated;
commit;
