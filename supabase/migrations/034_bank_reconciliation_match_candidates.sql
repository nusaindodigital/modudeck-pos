-- MODUDECK POS 034: tighten candidate matching and enforce account/date/direction/amount eligibility.
begin;

-- Return only candidates that can be valid matches under the existing posted-journal contract.
-- Credits on a bank statement are debits to the asset account; debits are credits to the asset account.
create or replace function public.get_workspace_bank_reconciliation_candidates(
  p_workspace_id uuid,p_reconciliation_id uuid
) returns table(journal_line_id uuid,entry_date date,entry_no text,description text,debit numeric,credit numeric,is_matched boolean)
language plpgsql security definer set search_path=''
as $$
declare r public.accounting_bank_reconciliations%rowtype;
begin
  if auth.uid() is null or not public.is_workspace_admin(p_workspace_id) then
    raise exception 'Hanya Owner atau Admin yang dapat melihat kandidat rekonsiliasi bank.';
  end if;
  select * into r from public.accounting_bank_reconciliations
  where id=p_reconciliation_id and workspace_id=p_workspace_id;
  if not found then raise exception 'Rekonsiliasi tidak ditemukan.'; end if;

  return query
  select jl.id,je.entry_date,je.entry_no,coalesce(jl.description,je.description),jl.debit,jl.credit,
    exists(select 1 from public.accounting_bank_statement_lines sl
      where sl.workspace_id=p_workspace_id and sl.matched_journal_line_id=jl.id)
  from public.journal_lines jl
  join public.journal_entries je on je.id=jl.journal_entry_id and je.workspace_id=jl.workspace_id
  where jl.workspace_id=p_workspace_id and jl.account_id=r.account_id
    and je.status='posted'
    and je.entry_date between r.period_start and r.period_end
    and (
      (jl.debit>0 and jl.credit=0)
      or (jl.credit>0 and jl.debit=0)
    )
  order by je.entry_date,je.created_at,jl.id;
end;
$$;

revoke all on function public.get_workspace_bank_reconciliation_candidates(uuid,uuid) from public,anon;
grant execute on function public.get_workspace_bank_reconciliation_candidates(uuid,uuid) to authenticated;

commit;
