-- MODUDECK POS 020: make shift closing RPC-only.
-- The frontend opens shifts with INSERT and closes them through the
-- SECURITY DEFINER close_cash_shift() RPC. It does not need direct UPDATE.
-- This prevents any workspace member from rewriting closing snapshots.
begin;

drop policy if exists "Members can close workspace shifts" on public.cash_shifts;
revoke update on public.cash_shifts from public, anon, authenticated;

comment on table public.cash_shifts is
  'Shift history. Authenticated clients may read and open shifts; closing is performed only through close_cash_shift().';

commit;
