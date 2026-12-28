-- MODUDECK POS 033: validated, idempotent bank statement CSV imports.
begin;

create table if not exists public.accounting_bank_statement_imports (
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null,
  reconciliation_id uuid not null,
  import_key text not null check(import_key ~ '^[0-9a-f]{64}$'),
  file_name text not null check(length(trim(file_name)) between 1 and 255),
  row_count integer not null check(row_count between 1 and 2000),
  imported_by uuid references auth.users(id),
  imported_at timestamptz not null default now(),
  unique(workspace_id,reconciliation_id,import_key),
  unique(id,workspace_id),
  foreign key(reconciliation_id,workspace_id)
    references public.accounting_bank_reconciliations(id,workspace_id) on delete cascade
);

alter table public.accounting_bank_statement_lines
  add column if not exists import_batch_id uuid,
  add column if not exists source_row_number integer;

do $add_import_fk$
begin
  if not exists(select 1 from pg_constraint where conrelid='public.accounting_bank_statement_lines'::regclass and conname='accounting_bank_statement_lines_import_fk') then
    alter table public.accounting_bank_statement_lines
      add constraint accounting_bank_statement_lines_import_fk
      foreign key(import_batch_id,workspace_id)
      references public.accounting_bank_statement_imports(id,workspace_id);
  end if;
end
$add_import_fk$;

create unique index if not exists accounting_bank_statement_lines_import_row_unique
  on public.accounting_bank_statement_lines(workspace_id,import_batch_id,source_row_number)
  where import_batch_id is not null;

alter table public.accounting_bank_statement_imports enable row level security;
drop policy if exists "Workspace admins read bank statement imports" on public.accounting_bank_statement_imports;
create policy "Workspace admins read bank statement imports" on public.accounting_bank_statement_imports
  for select to authenticated using(public.is_workspace_admin(workspace_id));
revoke all on public.accounting_bank_statement_imports from public,anon,authenticated;
grant select on public.accounting_bank_statement_imports to authenticated;

alter table public.accounting_bank_reconciliation_events
  drop constraint if exists accounting_bank_reconciliation_events_event_type_check;
alter table public.accounting_bank_reconciliation_events
  add constraint accounting_bank_reconciliation_events_event_type_check
  check(event_type in ('created','statement_line_added','line_matched','line_unmatched','reconciled','reopened','csv_imported'));

create or replace function public.import_workspace_bank_statement_csv(
  p_workspace_id uuid,
  p_reconciliation_id uuid,
  p_import_key text,
  p_file_name text,
  p_rows jsonb
) returns table(import_id uuid, imported_count integer)
language plpgsql security definer set search_path=''
as $$
declare
  v_reconciliation public.accounting_bank_reconciliations%rowtype;
  v_import_id uuid;
  v_row jsonb;
  v_date date;
  v_description text;
  v_reference text;
  v_debit numeric;
  v_credit numeric;
  v_row_number integer;
  v_count integer;
  v_inserted integer:=0;
begin
  if auth.uid() is null or not public.is_workspace_admin(p_workspace_id) then
    raise exception 'Hanya Owner atau Admin workspace yang dapat mengimpor mutasi bank.';
  end if;
  if p_import_key is null or p_import_key !~ '^[0-9a-f]{64}$' then
    raise exception 'Kunci file impor tidak valid.';
  end if;
  if p_file_name is null or length(trim(p_file_name)) not between 1 and 255 then
    raise exception 'Nama file tidak valid.';
  end if;
  if jsonb_typeof(p_rows)<>'array' then raise exception 'Data impor harus berupa daftar baris.'; end if;
  v_count:=jsonb_array_length(p_rows);
  if v_count<1 or v_count>2000 then raise exception 'Impor harus berisi 1 sampai 2.000 baris data.'; end if;

  select * into v_reconciliation from public.accounting_bank_reconciliations
  where id=p_reconciliation_id and workspace_id=p_workspace_id for update;
  if not found or v_reconciliation.status<>'draft' then
    raise exception 'Rekonsiliasi tidak ditemukan atau sudah final.';
  end if;

  if exists(select 1 from public.accounting_bank_statement_imports i
    where i.workspace_id=p_workspace_id and i.reconciliation_id=p_reconciliation_id and i.import_key=p_import_key) then
    raise exception 'File yang sama sudah pernah diimpor ke rekonsiliasi ini.';
  end if;

  -- Validate every row before writing anything. Any invalid row aborts the whole transaction.
  for v_row in select value from jsonb_array_elements(p_rows) loop
    begin
      v_row_number:=(v_row->>'row_number')::integer;
      v_date:=(v_row->>'transaction_date')::date;
      v_debit:=coalesce(nullif(v_row->>'debit','')::numeric,0);
      v_credit:=coalesce(nullif(v_row->>'credit','')::numeric,0);
    exception when others then
      raise exception 'Format tanggal, nomor baris, atau nominal tidak valid pada data impor.';
    end;
    v_description:=trim(coalesce(v_row->>'description',''));
    v_reference:=nullif(trim(coalesce(v_row->>'reference','')),'');
    if v_row_number is null or v_row_number<2 or v_row_number>1000000 then
      raise exception 'Nomor baris CSV tidak valid.';
    end if;
    if v_date is null or v_date not between v_reconciliation.period_start and v_reconciliation.period_end then
      raise exception 'Tanggal transaksi di luar rentang rekonsiliasi pada baris %.',v_row_number;
    end if;
    if length(v_description) not between 1 and 240 then
      raise exception 'Keterangan wajib diisi (maksimal 240 karakter) pada baris %.',v_row_number;
    end if;
    if v_reference is not null and length(v_reference)>160 then
      raise exception 'Referensi terlalu panjang pada baris %.',v_row_number;
    end if;
    if v_debit<0 or v_credit<0 or v_debit<>round(v_debit,2) or v_credit<>round(v_credit,2)
      or ((v_debit>0)=(v_credit>0)) then
      raise exception 'Isi tepat satu nominal debit/kredit positif dengan maksimal dua desimal pada baris %.',v_row_number;
    end if;
  end loop;

  insert into public.accounting_bank_statement_imports(workspace_id,reconciliation_id,import_key,file_name,row_count,imported_by)
  values(p_workspace_id,p_reconciliation_id,p_import_key,trim(p_file_name),v_count,auth.uid())
  returning id into v_import_id;

  for v_row in select value from jsonb_array_elements(p_rows) loop
    v_row_number:=(v_row->>'row_number')::integer;
    v_date:=(v_row->>'transaction_date')::date;
    v_debit:=coalesce(nullif(v_row->>'debit','')::numeric,0);
    v_credit:=coalesce(nullif(v_row->>'credit','')::numeric,0);
    v_description:=trim(v_row->>'description');
    v_reference:=nullif(trim(coalesce(v_row->>'reference','')),'');
    insert into public.accounting_bank_statement_lines(
      workspace_id,reconciliation_id,transaction_date,description,reference,
      statement_debit,statement_credit,import_batch_id,source_row_number
    ) values (
      p_workspace_id,p_reconciliation_id,v_date,v_description,v_reference,
      v_debit,v_credit,v_import_id,v_row_number
    );
    v_inserted:=v_inserted+1;
  end loop;

  insert into public.accounting_bank_reconciliation_events(
    workspace_id,reconciliation_id,event_type,actor_id,details
  ) values (
    p_workspace_id,p_reconciliation_id,'csv_imported',auth.uid(),
    jsonb_build_object('import_id',v_import_id,'file_name',trim(p_file_name),'row_count',v_inserted,'import_key',p_import_key)
  );
  return query select v_import_id,v_inserted;
end;
$$;

revoke all on function public.import_workspace_bank_statement_csv(uuid,uuid,text,text,jsonb) from public,anon;
grant execute on function public.import_workspace_bank_statement_csv(uuid,uuid,text,text,jsonb) to authenticated;

commit;
