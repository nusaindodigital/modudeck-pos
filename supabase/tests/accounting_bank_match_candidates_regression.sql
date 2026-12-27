-- MODUDECK POS 034: bank candidate RPC security and scope contract.
begin;
do $$
declare d text;
begin
  if not has_function_privilege('authenticated','public.get_workspace_bank_reconciliation_candidates(uuid,uuid)','EXECUTE') then
    raise exception 'Authenticated candidate RPC execution grant is missing.';
  end if;
  if has_function_privilege('anon','public.get_workspace_bank_reconciliation_candidates(uuid,uuid)','EXECUTE') then
    raise exception 'Anonymous candidate RPC execution must be revoked.';
  end if;
  if exists(select 1 from aclexplode(coalesce(
    (select proacl from pg_proc where oid='public.get_workspace_bank_reconciliation_candidates(uuid,uuid)'::regprocedure),
    acldefault('f',(select proowner from pg_proc where oid='public.get_workspace_bank_reconciliation_candidates(uuid,uuid)'::regprocedure))
  )) a where a.grantee=0 and a.privilege_type='EXECUTE') then
    raise exception 'PUBLIC candidate RPC execution must be revoked.';
  end if;
  select pg_get_functiondef('public.get_workspace_bank_reconciliation_candidates(uuid,uuid)'::regprocedure) into d;
  if position('is_workspace_admin' in d)=0 or position('jl.workspace_id' in d)=0 or position('r.account_id' in d)=0 then
    raise exception 'Candidate RPC must enforce workspace and bank account isolation.';
  end if;
  if position('posted' in d)=0 or position('r.period_start' in d)=0 or position('r.period_end' in d)=0 then
    raise exception 'Candidate RPC must restrict candidates to posted journals within the reconciliation period.';
  end if;
  if position('jl.debit' in d)=0 or position('jl.credit' in d)=0 then
    raise exception 'Candidate RPC must restrict to one-sided debit or credit lines.';
  end if;
end;
$$;
rollback;
