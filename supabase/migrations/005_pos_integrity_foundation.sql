-- MODUDECK Lontar Sewu - Migration 005
-- Safe POS integrity foundation. Adds nullable shift linkage and tightens
-- execution privileges for helper functions. Does not rewrite historical rows.
--
-- Apply only after a verified Supabase backup and review of live function
-- definitions/policies. This migration is designed to be additive.

begin;

-- 1) Link new POS sales to the cashier shift that created them.
-- Existing sales remain NULL and are not backfilled with guessed shift IDs.
alter table public.sales
  add column if not exists shift_id uuid;

do $$
begin
  if not exists (
    select 1
    from pg_constraint
    where conrelid = 'public.sales'::regclass
      and conname = 'sales_shift_id_fkey'
  ) then
    alter table public.sales
      add constraint sales_shift_id_fkey
      foreign key (shift_id)
      references public.cash_shifts(id)
      on delete set null;
  end if;
end $$;

create index if not exists sales_workspace_shift_created_idx
  on public.sales (workspace_id, shift_id, created_at desc)
  where shift_id is not null;

-- 2) Tighten helper-function execution. Trigger execution of handle_new_user
-- continues to work; trigger functions do not require callers to have EXECUTE.
revoke all on function public.handle_new_user() from public;
revoke all on function public.handle_new_user() from anon;
revoke all on function public.handle_new_user() from authenticated;

revoke all on function public.is_workspace_admin(uuid) from public;
revoke all on function public.is_workspace_admin(uuid) from anon;
grant execute on function public.is_workspace_admin(uuid) to authenticated;

revoke all on function public.is_workspace_member(uuid) from public;
revoke all on function public.is_workspace_member(uuid) from anon;
grant execute on function public.is_workspace_member(uuid) to authenticated;

revoke all on function public.make_workspace_slug(text) from public;
revoke all on function public.make_workspace_slug(text) from anon;
revoke all on function public.make_workspace_slug(text) from authenticated;

commit;

-- Verification after applying:
-- select column_name, data_type, is_nullable
-- from information_schema.columns
-- where table_schema='public' and table_name='sales' and column_name='shift_id';
--
-- select indexname, indexdef from pg_indexes
-- where schemaname='public' and tablename='sales'
--   and indexname='sales_workspace_shift_created_idx';
--
-- select routine_name, grantee, privilege_type
-- from information_schema.routine_privileges
-- where specific_schema='public'
--   and routine_name in ('handle_new_user','is_workspace_admin',
--                        'is_workspace_member','make_workspace_slug')
-- order by routine_name, grantee;
--
-- IMPORTANT: this migration only adds the nullable relationship. The frontend
-- checkout RPC must be updated in a coordinated next step to pass the active
-- shift_id. Until then, the existing time-window fallback in close_cash_shift
-- remains in place and legacy POS behavior is unchanged.
