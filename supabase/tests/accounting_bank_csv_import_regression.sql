-- Rollback-safe security and contract audit for bank CSV imports.
begin;

do $$
declare v_count integer;
begin
  if not (select relrowsecurity from pg_class where oid='public.accounting_bank_statement_imports'::regclass) then
    raise exception 'RLS is not enabled on bank statement imports.';
  end if;
  select count(*) into v_count from pg_policies
    where schemaname='public' and tablename='accounting_bank_statement_imports';
  if v_count<>1 then raise exception 'Expected exactly one bank import read policy, found %.',v_count; end if;
  if has_table_privilege('authenticated','public.accounting_bank_statement_imports','INSERT')
    or has_table_privilege('authenticated','public.accounting_bank_statement_imports','UPDATE')
    or has_table_privilege('authenticated','public.accounting_bank_statement_imports','DELETE') then
    raise exception 'Authenticated users must not directly mutate import batches.';
  end if;
  if has_table_privilege('authenticated','public.accounting_bank_statement_lines','INSERT')
    or has_table_privilege('authenticated','public.accounting_bank_statement_lines','UPDATE')
    or has_table_privilege('authenticated','public.accounting_bank_statement_lines','DELETE') then
    raise exception 'Authenticated users must not directly mutate statement lines.';
  end if;
  if not has_function_privilege('authenticated','public.import_workspace_bank_statement_csv(uuid,uuid,text,text,jsonb)','EXECUTE') then
    raise exception 'Authenticated import RPC execute grant is missing.';
  end if;
  if has_function_privilege('anon','public.import_workspace_bank_statement_csv(uuid,uuid,text,text,jsonb)','EXECUTE') then
    raise exception 'Anonymous import RPC execution must be revoked.';
  end if;
  if exists(select 1 from aclexplode(coalesce((select proacl from pg_proc where oid='public.import_workspace_bank_statement_csv(uuid,uuid,text,text,jsonb)'::regprocedure),acldefault('f',(select proowner from pg_proc where oid='public.import_workspace_bank_statement_csv(uuid,uuid,text,text,jsonb)'::regprocedure)))) a where a.grantee=0 and a.privilege_type='EXECUTE') then
    raise exception 'PUBLIC import RPC execution must be revoked.';
  end if;
  if not exists(select 1 from pg_constraint where conrelid='public.accounting_bank_statement_lines'::regclass
    and conname='accounting_bank_statement_lines_import_fk') then
    raise exception 'Import batch tenant-scoped foreign key is missing.';
  end if;
  if not exists(select 1 from pg_indexes where schemaname='public'
    and indexname='accounting_bank_statement_lines_import_row_unique') then
    raise exception 'Imported source row idempotency index is missing.';
  end if;
end;
$$;

rollback;
