-- MODUDECK POS 031: workspace-scoped general ledger and financial statement read models.
-- Reports use posted journals only. Reversed source journals are excluded; posted reversals are included.
begin;

create or replace function public.get_workspace_accounting_balances(
  p_workspace_id uuid,
  p_date_from date,
  p_date_to date
)
returns table (
  account_id uuid,
  account_code text,
  account_name text,
  account_type text,
  normal_balance text,
  opening_debit numeric,
  opening_credit numeric,
  period_debit numeric,
  period_credit numeric,
  closing_debit numeric,
  closing_credit numeric
)
language plpgsql
security definer
set search_path = ''
as $$
begin
  if auth.uid() is null or not public.is_workspace_admin(p_workspace_id) then
    raise exception 'Hanya Owner atau Admin workspace yang dapat melihat laporan akuntansi.';
  end if;
  if p_date_from is null or p_date_to is null or p_date_from > p_date_to then
    raise exception 'Rentang tanggal laporan tidak valid.';
  end if;

  return query
  select
    coa.id,
    coa.code,
    coa.name,
    coa.account_type,
    coa.normal_balance,
    coalesce(sum(jl.debit) filter (where je.id is not null and je.entry_date < p_date_from),0)::numeric,
    coalesce(sum(jl.credit) filter (where je.id is not null and je.entry_date < p_date_from),0)::numeric,
    coalesce(sum(jl.debit) filter (where je.id is not null and je.entry_date between p_date_from and p_date_to),0)::numeric,
    coalesce(sum(jl.credit) filter (where je.id is not null and je.entry_date between p_date_from and p_date_to),0)::numeric,
    coalesce(sum(jl.debit) filter (where je.id is not null),0)::numeric,
    coalesce(sum(jl.credit) filter (where je.id is not null),0)::numeric
  from public.chart_of_accounts coa
  left join public.journal_lines jl
    on jl.account_id=coa.id and jl.workspace_id=coa.workspace_id
  left join public.journal_entries je
    on je.id=jl.journal_entry_id and je.workspace_id=jl.workspace_id
   and je.status='posted' and je.entry_date <= p_date_to
  where coa.workspace_id=p_workspace_id
  group by coa.id,coa.code,coa.name,coa.account_type,coa.normal_balance
  order by coa.code;
end;
$$;

create or replace function public.get_workspace_general_ledger(
  p_workspace_id uuid,
  p_account_id uuid,
  p_date_from date,
  p_date_to date
)
returns table (
  entry_date date,
  entry_no text,
  journal_description text,
  source_type text,
  line_description text,
  debit numeric,
  credit numeric,
  running_balance numeric
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_normal_balance text;
  v_opening_balance numeric(16,2);
begin
  if auth.uid() is null or not public.is_workspace_admin(p_workspace_id) then
    raise exception 'Hanya Owner atau Admin workspace yang dapat melihat buku besar.';
  end if;
  if p_date_from is null or p_date_to is null or p_date_from > p_date_to then
    raise exception 'Rentang tanggal buku besar tidak valid.';
  end if;

  select coa.normal_balance into v_normal_balance
  from public.chart_of_accounts coa
  where coa.id=p_account_id and coa.workspace_id=p_workspace_id;
  if not found then raise exception 'Akun tidak ditemukan pada workspace ini.'; end if;

  select coalesce(sum(case when v_normal_balance='debit' then jl.debit-jl.credit else jl.credit-jl.debit end),0)
    into v_opening_balance
  from public.journal_lines jl
  join public.journal_entries je
    on je.id=jl.journal_entry_id and je.workspace_id=jl.workspace_id
  where jl.workspace_id=p_workspace_id and jl.account_id=p_account_id
    and je.status='posted' and je.entry_date < p_date_from;

  return query
  with period_lines as (
    select je.entry_date,je.entry_no,je.description as journal_description,je.source_type,
      jl.description as line_description,jl.debit,jl.credit,jl.created_at,jl.id,
      case when v_normal_balance='debit' then jl.debit-jl.credit else jl.credit-jl.debit end as signed_amount
    from public.journal_lines jl
    join public.journal_entries je
      on je.id=jl.journal_entry_id and je.workspace_id=jl.workspace_id
    where jl.workspace_id=p_workspace_id and jl.account_id=p_account_id
      and je.status='posted' and je.entry_date between p_date_from and p_date_to
  )
  select pl.entry_date,pl.entry_no,pl.journal_description,pl.source_type,pl.line_description,
    pl.debit,pl.credit,
    (v_opening_balance + sum(pl.signed_amount) over(order by pl.entry_date,pl.created_at,pl.id rows between unbounded preceding and current row))::numeric
  from period_lines pl
  order by pl.entry_date,pl.created_at,pl.id;
end;
$$;

revoke all on function public.get_workspace_accounting_balances(uuid,date,date) from public,anon;
revoke all on function public.get_workspace_general_ledger(uuid,uuid,date,date) from public,anon;
grant execute on function public.get_workspace_accounting_balances(uuid,date,date) to authenticated;
grant execute on function public.get_workspace_general_ledger(uuid,uuid,date,date) to authenticated;

commit;
