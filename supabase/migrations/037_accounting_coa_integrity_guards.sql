-- MODUDECK POS 037: protect chart-of-accounts semantics after accounting use.
begin;
create or replace function public.guard_chart_of_accounts_integrity()
returns trigger language plpgsql security definer set search_path = ''
as $$
begin
  if new.account_type is distinct from old.account_type
     or new.normal_balance is distinct from old.normal_balance then
    if exists (select 1 from public.journal_lines jl where jl.account_id=old.id and jl.workspace_id=old.workspace_id) then
      raise exception 'Jenis dan saldo normal akun tidak dapat diubah karena akun sudah digunakan dalam jurnal.';
    end if;
    if exists (select 1 from public.accounting_payment_mappings m where m.account_id=old.id and m.workspace_id=old.workspace_id)
      or exists (select 1 from public.accounting_expense_mappings m where m.account_id=old.id and m.workspace_id=old.workspace_id)
      or exists (select 1 from public.accounting_payroll_settings s where s.payroll_payable_account_id=old.id and s.workspace_id=old.workspace_id)
      or exists (select 1 from public.accounting_payroll_mappings m where m.account_id=old.id and m.workspace_id=old.workspace_id) then
      raise exception 'Jenis akun tidak dapat diubah selama masih digunakan dalam pemetaan akuntansi.';
    end if;
  end if;
  if old.is_active and not new.is_active then
    if exists (select 1 from public.accounting_payment_mappings m where m.account_id=old.id and m.workspace_id=old.workspace_id)
      or exists (select 1 from public.accounting_expense_mappings m where m.account_id=old.id and m.workspace_id=old.workspace_id)
      or exists (select 1 from public.accounting_payroll_settings s where s.payroll_payable_account_id=old.id and s.workspace_id=old.workspace_id)
      or exists (select 1 from public.accounting_payroll_mappings m where m.account_id=old.id and m.workspace_id=old.workspace_id) then
      raise exception 'Akun tidak dapat dinonaktifkan selama masih digunakan dalam pemetaan akuntansi. Ubah pemetaan terlebih dahulu.';
    end if;
  end if;
  new.updated_at := now();
  return new;
end;
$$;
drop trigger if exists chart_of_accounts_integrity_guard on public.chart_of_accounts;
create trigger chart_of_accounts_integrity_guard before update on public.chart_of_accounts
for each row execute function public.guard_chart_of_accounts_integrity();
revoke all on function public.guard_chart_of_accounts_integrity() from public,anon,authenticated;
commit;
