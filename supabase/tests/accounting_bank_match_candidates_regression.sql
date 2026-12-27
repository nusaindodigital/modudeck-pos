-- MODUDECK POS: regression contracts for safer bank reconciliation matching.
-- This audit is rollback-safe and does not create or mutate workspace data.
begin;

do $$
declare
  v_definition text;
begin
  if not has_function_privilege('authenticated',
    'public.get_workspace_bank_reconciliation_candidates(uuid,uuid)','EXECUTE') then
    raise exception 'Authenticated candidate RPC execution grant is missing.';
  end if;
  if has_function_privilege('anon',
    'public.get_workspace_bank_reconciliation_candidates(uuid,uuid)','EXECUTE') then
    raise exception 'Anonymous candidate RPC execution must be revoked.';
  end if;
  if exists(
    select 1
    from aclexplode(coalesce(
      (select proacl from pg_proc
       where oid='public.get_workspace_bank_reconciliation_candidates(uuid,uuid)'::regprocedure),
      acldefault('f',(select proowner from pg_proc
       where oid='public.get_workspace_bank_reconciliation_candidates(uuid,uuid)'::regprocedure))
    )) a
    where a.grantee=0 and a.privilege_type='EXECUTE'
  ) then
    raise exception 'PUBLIC candidate RPC execution must be revoked.';
  end if;

  select pg_get_functiondef('public.get_workspace_bank_reconciliation_candidates(uuid,uuid)'::regprocedure)
    into v_definition;
  if position('je.status = ''posted''' in v_definition)=0
    and position('je.status=''posted''' in v_definition)=0 then
    raise exception 'Candidate RPC must only expose posted journal entries.';
  end if;
  if position('jl.account_id = r.account_id' in v_definition)=0
    and position('jl.account_id=r.account_id' in v_definition)=0 then
    raise exception 'Candidate RPC must be scoped to the reconciliation bank account.';
  end if;
  if position('r.period_start' in v_definition)=0 or position('r.period_end' in v_definition)=0 then
    raise exception 'Candidate RPC must be scoped to reconciliation date range.';
  end if;
  if position('jl.debit > 0' in v_definition)=0 and position('jl.debit>0' in v_definition)=0 then
    raise exception 'Candidate RPC must filter debit-only or credit-only journal lines.';
  end if;
end;
$$;

rollback;
