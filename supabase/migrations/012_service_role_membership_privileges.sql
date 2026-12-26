-- MODUDECK POS - Migration 012
-- Restore the minimum SQL privileges required by the trusted Edge Function.
-- RLS remains enabled; service_role bypasses RLS, but still needs table privileges.

begin;

grant usage on schema public to service_role;
grant select, insert on table public.memberships to service_role;

commit;
