-- MODUDECK POS - Migration 010
-- Allow workspace owners/admins to resolve audit actor IDs to profile names.
-- Scope is limited to users who are members of a workspace administered by the viewer.

begin;

drop policy if exists "Workspace admins can read member profiles" on public.profiles;
create policy "Workspace admins can read member profiles"
  on public.profiles
  for select
  to authenticated
  using (
    exists (
      select 1
      from public.memberships m
      where m.user_id = profiles.id
        and public.is_workspace_admin(m.workspace_id)
    )
  );

grant select on public.profiles to authenticated;

comment on policy "Workspace admins can read member profiles" on public.profiles is
  'Allows workspace owners/admins to resolve names for members in workspaces they administer.';

commit;
