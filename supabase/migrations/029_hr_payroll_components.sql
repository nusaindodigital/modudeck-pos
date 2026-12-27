-- MODUDECK POS 029: controlled payroll components for auditable payslips.
-- Components are editable only while the payroll period is Draft and must reconcile exactly.
begin;

revoke insert, update, delete, truncate on public.hr_payroll_items from authenticated;
grant select on public.hr_payroll_items to authenticated;

create or replace function public.set_workspace_payroll_entry_items(
  target_workspace uuid,
  target_entry uuid,
  p_items jsonb
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  entry_row public.hr_payroll_entries%rowtype;
  period_status text;
  earning_total numeric(14,2);
  deduction_total numeric(14,2);
  item_count integer;
  item jsonb;
begin
  if auth.uid() is null or not public.is_workspace_finance(target_workspace) then
    raise exception 'Hanya Owner, Admin, atau Finance yang dapat mengelola komponen payroll.';
  end if;
  if jsonb_typeof(p_items) <> 'array' then
    raise exception 'Komponen payroll harus dikirim sebagai daftar.';
  end if;
  if jsonb_array_length(p_items) > 50 then
    raise exception 'Maksimal 50 komponen per pegawai.';
  end if;

  select * into entry_row
  from public.hr_payroll_entries
  where workspace_id=target_workspace and id=target_entry
  for update;
  if not found then raise exception 'Entri payroll tidak ditemukan.'; end if;

  select status into period_status
  from public.hr_payroll_periods
  where workspace_id=target_workspace and id=entry_row.payroll_period_id
  for update;
  if period_status is distinct from 'draft' then
    raise exception 'Komponen hanya dapat diubah saat periode payroll masih Draft.';
  end if;

  select
    count(*),
    coalesce(sum(case when x.item_type='earning' then x.amount else 0 end),0),
    coalesce(sum(case when x.item_type='deduction' then x.amount else 0 end),0)
  into item_count,earning_total,deduction_total
  from jsonb_to_recordset(p_items) as x(
    item_type text, item_code text, item_label text, amount numeric,
    source text, notes text
  );

  if exists (
    select 1
    from jsonb_to_recordset(p_items) as x(
      item_type text, item_code text, item_label text, amount numeric,
      source text, notes text
    )
    where x.item_type not in ('earning','deduction')
      or nullif(trim(x.item_code),'') is null
      or nullif(trim(x.item_label),'') is null
      or x.amount is null or x.amount <= 0 or x.amount <> round(x.amount,2)
      or coalesce(x.source,'manual') not in ('manual','attendance','overtime','statutory','system')
  ) then
    raise exception 'Ada komponen dengan jenis, kode, nama, sumber, atau nominal yang tidak valid.';
  end if;

  if earning_total <> entry_row.gross_amount or deduction_total <> entry_row.deduction_amount then
    raise exception 'Total komponen tidak cocok. Penghasilan harus % dan potongan harus %.',
      entry_row.gross_amount,entry_row.deduction_amount;
  end if;
  if item_count = 0 and (entry_row.gross_amount <> 0 or entry_row.deduction_amount <> 0) then
    raise exception 'Tambahkan rincian komponen penghasilan dan potongan sebelum menyimpan.';
  end if;

  delete from public.hr_payroll_items
  where workspace_id=target_workspace and payroll_entry_id=target_entry;

  insert into public.hr_payroll_items(
    workspace_id,payroll_entry_id,item_type,item_code,item_label,amount,source,notes
  )
  select target_workspace,target_entry,x.item_type,x.item_code,x.item_label,
    x.amount,coalesce(x.source,'manual'),x.notes
  from jsonb_to_recordset(p_items) as x(
    item_type text, item_code text, item_label text, amount numeric,
    source text, notes text
  );
end;
$$;

revoke all on function public.set_workspace_payroll_entry_items(uuid,uuid,jsonb) from public,anon;
grant execute on function public.set_workspace_payroll_entry_items(uuid,uuid,jsonb) to authenticated;

-- Submission is blocked until every non-zero earning/deduction total has an itemized breakdown.
-- This trigger also protects callers that might update period status outside the intended RPC.
create or replace function public.guard_hr_payroll_submission_components()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if old.status='draft' and new.status='review' then
    if exists (
      select 1
      from public.hr_payroll_entries e
      left join lateral (
        select count(*) as item_count,
          coalesce(sum(i.amount) filter (where i.item_type='earning'),0) as earning_total,
          coalesce(sum(i.amount) filter (where i.item_type='deduction'),0) as deduction_total
        from public.hr_payroll_items i
        where i.workspace_id=e.workspace_id and i.payroll_entry_id=e.id
      ) totals on true
      where e.workspace_id=new.workspace_id and e.payroll_period_id=new.id
        and (
          totals.earning_total <> e.gross_amount
          or totals.deduction_total <> e.deduction_amount
          or (totals.item_count=0 and (e.gross_amount>0 or e.deduction_amount>0))
        )
    ) then
      raise exception 'Rincian komponen setiap pegawai harus lengkap dan cocok dengan total bruto serta potongan sebelum payroll dikirim.';
    end if;
  end if;
  return new;
end;
$$;
revoke all on function public.guard_hr_payroll_submission_components() from public,anon,authenticated;
drop trigger if exists hr_payroll_submission_components_guard on public.hr_payroll_periods;
create trigger hr_payroll_submission_components_guard
before update of status on public.hr_payroll_periods
for each row execute function public.guard_hr_payroll_submission_components();

commit;
