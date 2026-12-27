-- MODUDECK POS 022: accounting mapping regression.
-- Read-only assertions against a dedicated test database after migration 022.
-- Does not create, update, or delete business transactions.

do $mapping_audit$
declare
  v_missing_payment integer;
  v_invalid_payment integer;
  v_invalid_expense integer;
  v_bad_function integer;
begin
  select count(*) into v_missing_payment
  from public.workspaces w
  cross join (values ('cash'),('qris'),('transfer'),('debit')) as pm(method)
  left join public.accounting_payment_mappings m
    on m.workspace_id=w.id and m.payment_method=pm.method
  where m.id is null;

  if v_missing_payment>0 then
    raise exception 'FAIL: % default payment account mappings are missing.',v_missing_payment;
  end if;

  select count(*) into v_invalid_payment
  from public.accounting_payment_mappings m
  join public.chart_of_accounts a on a.id=m.account_id and a.workspace_id=m.workspace_id
  where a.account_type<>'asset' or not a.is_active;
  if v_invalid_payment>0 then
    raise exception 'FAIL: payment mappings must point to active asset accounts.';
  end if;

  select count(*) into v_invalid_expense
  from public.accounting_expense_mappings m
  join public.chart_of_accounts a on a.id=m.account_id and a.workspace_id=m.workspace_id
  where a.account_type<>'expense' or not a.is_active;
  if v_invalid_expense>0 then
    raise exception 'FAIL: expense mappings must point to active expense accounts.';
  end if;

  if position('accounting_payment_mappings' in lower(pg_get_functiondef('public.post_sale_journal(uuid)'::regprocedure)))=0
     or position('accounting_expense_mappings' in lower(pg_get_functiondef('public.post_expense_journal(uuid)'::regprocedure)))=0 then
    raise exception 'FAIL: automatic journal functions do not use configurable mappings.';
  end if;

  raise notice 'PASS: all workspaces have four valid payment mappings; expense mappings are type-safe; automatic journal functions use the mapping tables.';
end
$mapping_audit$;
