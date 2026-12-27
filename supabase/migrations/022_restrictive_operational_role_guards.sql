-- MODUDECK POS 022: restrictive operational role guards.
-- RESTRICTIVE policies AND together with any legacy permissive policies,
-- preventing older broad member policies from granting forbidden operations.
begin;

drop policy if exists "Authorized operators only can add workspace expenses" on public.expenses;
create policy "Authorized operators only can add workspace expenses"
  on public.expenses
  as restrictive
  for insert to authenticated
  with check (
    exists (
      select 1
      from public.memberships m
      where m.workspace_id = expenses.workspace_id
        and m.user_id = auth.uid()
        and m.role in ('owner','admin','cashier')
    )
  );

drop policy if exists "Authorized operators only can open workspace shifts" on public.cash_shifts;
create policy "Authorized operators only can open workspace shifts"
  on public.cash_shifts
  as restrictive
  for insert to authenticated
  with check (
    opened_by = auth.uid()
    and exists (
      select 1
      from public.memberships m
      where m.workspace_id = cash_shifts.workspace_id
        and m.user_id = auth.uid()
        and m.role in ('owner','admin','cashier')
    )
  );

commit;
