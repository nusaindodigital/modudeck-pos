-- MODUDECK POS 028: controlled payroll review, approval and payment lifecycle.
-- Finance prepares/submits; a different Owner/Admin approves; a different Owner/Admin records payment.
-- Submitted payroll becomes immutable. No statutory payroll formulas are introduced.
begin;

alter table public.hr_payroll_periods
  add column if not exists reviewed_entry_count integer,
  add column if not exists reviewed_gross_amount numeric(14,2),
  add column if not exists reviewed_deduction_amount numeric(14,2),
  add column if not exists reviewed_net_amount numeric(14,2);

do $constraints$
begin
  if not exists (select 1 from pg_constraint where conrelid='public.hr_payroll_periods'::regclass and conname='hr_payroll_review_snapshot_valid') then
    alter table public.hr_payroll_periods add constraint hr_payroll_review_snapshot_valid
      check (
        (reviewed_entry_count is null and reviewed_gross_amount is null and reviewed_deduction_amount is null and reviewed_net_amount is null)
        or
        (reviewed_entry_count > 0 and reviewed_gross_amount >= 0 and reviewed_deduction_amount >= 0
          and reviewed_net_amount = reviewed_gross_amount - reviewed_deduction_amount)
      );
  end if;
  if not exists (select 1 from pg_constraint where conrelid='public.hr_payroll_periods'::regclass and conname='hr_payroll_review_status_snapshot') then
    alter table public.hr_payroll_periods add constraint hr_payroll_review_status_snapshot
      check (status not in ('review','approved','paid') or reviewed_entry_count is not null);
  end if;
end
$constraints$;

create table if not exists public.hr_payroll_audit_log (
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null,
  payroll_period_id uuid not null,
  event_type text not null check (event_type in ('submitted','approved','paid','voided')),
  from_status text not null check (from_status in ('draft','review','approved','paid','void')),
  to_status text not null check (to_status in ('draft','review','approved','paid','void')),
  actor_id uuid references auth.users(id) on delete set null,
  occurred_at timestamptz not null default now(),
  details jsonb not null default '{}'::jsonb,
  constraint hr_payroll_audit_period_workspace_fk foreign key (workspace_id,payroll_period_id)
    references public.hr_payroll_periods(workspace_id,id) on delete cascade
);
create index if not exists hr_payroll_audit_period_time_idx
  on public.hr_payroll_audit_log(workspace_id,payroll_period_id,occurred_at desc);
alter table public.hr_payroll_audit_log enable row level security;
drop policy if exists "Finance roles can read payroll audit" on public.hr_payroll_audit_log;
create policy "Finance roles can read payroll audit"
  on public.hr_payroll_audit_log for select to authenticated
  using (public.is_workspace_finance(workspace_id));
revoke all on public.hr_payroll_audit_log from public, anon, authenticated;
grant select on public.hr_payroll_audit_log to authenticated;


create or replace function public.guard_hr_payroll_period_insert()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if new.status <> 'draft' then
    raise exception 'Periode payroll baru harus berstatus draft.';
  end if;
  new.created_by := auth.uid();
  new.reviewed_by := null;
  new.reviewed_at := null;
  new.approved_by := null;
  new.approved_at := null;
  new.paid_by := null;
  new.paid_at := null;
  new.reviewed_entry_count := null;
  new.reviewed_gross_amount := null;
  new.reviewed_deduction_amount := null;
  new.reviewed_net_amount := null;
  return new;
end;
$$;
drop trigger if exists hr_payroll_period_draft_insert_guard on public.hr_payroll_periods;
create trigger hr_payroll_period_draft_insert_guard
before insert on public.hr_payroll_periods
for each row execute function public.guard_hr_payroll_period_insert();

create or replace function public.reject_hr_payroll_audit_mutation()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if tg_op = 'DELETE' and pg_trigger_depth() > 1 then
    return old;
  end if;
  raise exception 'Riwayat audit payroll bersifat append-only dan tidak dapat diubah atau dihapus.';
end;
$$;
drop trigger if exists hr_payroll_audit_append_only on public.hr_payroll_audit_log;
create trigger hr_payroll_audit_append_only
before update or delete on public.hr_payroll_audit_log
for each row execute function public.reject_hr_payroll_audit_mutation();

create or replace function public.guard_hr_payroll_detail_mutations()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  period_status text;
  target_workspace uuid;
  target_period uuid;
begin
  if tg_op = 'DELETE' then
    target_workspace := old.workspace_id;
    if tg_table_name = 'hr_payroll_entries' then target_period := old.payroll_period_id;
    else
      select e.payroll_period_id into target_period
      from public.hr_payroll_entries e
      where e.workspace_id=old.workspace_id and e.id=old.payroll_entry_id;
    end if;
  else
    target_workspace := new.workspace_id;
    if tg_table_name = 'hr_payroll_entries' then target_period := new.payroll_period_id;
    else
      select e.payroll_period_id into target_period
      from public.hr_payroll_entries e
      where e.workspace_id=new.workspace_id and e.id=new.payroll_entry_id;
    end if;
  end if;

  select p.status into period_status
  from public.hr_payroll_periods p
  where p.workspace_id=target_workspace and p.id=target_period
  for update;

  if period_status is distinct from 'draft' then
    raise exception 'Rincian payroll hanya dapat diubah saat periode berstatus draft.';
  end if;
  if tg_table_name = 'hr_payroll_entries' and tg_op <> 'DELETE' then
    if new.calculation_status <> 'manual_draft' then
      raise exception 'Entri baru hanya boleh berstatus manual_draft; status proses mengikuti periode payroll.';
    end if;
  end if;

  if tg_op = 'DELETE' then return old; end if;
  return new;
end;
$$;

drop trigger if exists hr_payroll_entries_draft_guard on public.hr_payroll_entries;
create trigger hr_payroll_entries_draft_guard
before insert or update or delete on public.hr_payroll_entries
for each row execute function public.guard_hr_payroll_detail_mutations();
drop trigger if exists hr_payroll_items_draft_guard on public.hr_payroll_items;
create trigger hr_payroll_items_draft_guard
before insert or update or delete on public.hr_payroll_items
for each row execute function public.guard_hr_payroll_detail_mutations();

-- Draft data may be inserted by Finance. All edits/deletes and state changes are routed
-- through narrow SECURITY DEFINER functions, preventing direct status manipulation.
revoke update, delete, truncate on public.hr_payroll_periods from authenticated;
revoke update, delete, truncate on public.hr_payroll_entries from authenticated;
revoke update, delete, truncate on public.hr_payroll_items from authenticated;
grant select, insert on public.hr_payroll_periods to authenticated;
grant select, insert on public.hr_payroll_entries to authenticated;
grant select, insert on public.hr_payroll_items to authenticated;

create or replace function public.submit_workspace_payroll_period(target_workspace uuid, target_period uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  period_row public.hr_payroll_periods%rowtype;
  entry_count integer;
  gross_total numeric(14,2);
  deduction_total numeric(14,2);
  net_total numeric(14,2);
begin
  if auth.uid() is null or not public.is_workspace_finance(target_workspace) then
    raise exception 'Hanya Owner, Admin, atau Finance yang dapat mengirim payroll untuk ditinjau.';
  end if;
  select * into period_row
  from public.hr_payroll_periods
  where workspace_id=target_workspace and id=target_period
  for update;
  if not found then raise exception 'Periode payroll tidak ditemukan.'; end if;
  if period_row.status <> 'draft' then raise exception 'Hanya payroll draft yang dapat dikirim untuk ditinjau.'; end if;

  select count(*), coalesce(sum(gross_amount),0), coalesce(sum(deduction_amount),0), coalesce(sum(net_amount),0)
    into entry_count,gross_total,deduction_total,net_total
  from public.hr_payroll_entries
  where workspace_id=target_workspace and payroll_period_id=target_period;
  if entry_count = 0 then raise exception 'Payroll belum memiliki rincian pegawai.'; end if;
  if net_total <> gross_total - deduction_total then raise exception 'Total payroll tidak seimbang.'; end if;

  update public.hr_payroll_periods
  set status='review', reviewed_by=auth.uid(), reviewed_at=now(),
      reviewed_entry_count=entry_count, reviewed_gross_amount=gross_total,
      reviewed_deduction_amount=deduction_total, reviewed_net_amount=net_total
  where workspace_id=target_workspace and id=target_period;

  insert into public.hr_payroll_audit_log(workspace_id,payroll_period_id,event_type,from_status,to_status,actor_id,details)
  values(target_workspace,target_period,'submitted','draft','review',auth.uid(),
    jsonb_build_object('entry_count',entry_count,'gross_amount',gross_total,'deduction_amount',deduction_total,'net_amount',net_total));
end;
$$;

create or replace function public.approve_workspace_payroll_period(target_workspace uuid, target_period uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  period_row public.hr_payroll_periods%rowtype;
begin
  if auth.uid() is null or not public.is_workspace_admin(target_workspace) then
    raise exception 'Persetujuan payroll hanya dapat dilakukan Owner atau Admin.';
  end if;
  select * into period_row
  from public.hr_payroll_periods
  where workspace_id=target_workspace and id=target_period
  for update;
  if not found then raise exception 'Periode payroll tidak ditemukan.'; end if;
  if period_row.status <> 'review' then raise exception 'Hanya payroll berstatus review yang dapat disetujui.'; end if;
  if period_row.reviewed_by = auth.uid() then raise exception 'Penyusun/pengirim payroll tidak boleh menyetujui payroll yang sama.'; end if;
  update public.hr_payroll_periods
  set status='approved',approved_by=auth.uid(),approved_at=now()
  where workspace_id=target_workspace and id=target_period;
  insert into public.hr_payroll_audit_log(workspace_id,payroll_period_id,event_type,from_status,to_status,actor_id,details)
  values(target_workspace,target_period,'approved','review','approved',auth.uid(),
    jsonb_build_object('entry_count',period_row.reviewed_entry_count,'gross_amount',period_row.reviewed_gross_amount,
      'deduction_amount',period_row.reviewed_deduction_amount,'net_amount',period_row.reviewed_net_amount));
end;
$$;

create or replace function public.mark_workspace_payroll_period_paid(target_workspace uuid, target_period uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  period_row public.hr_payroll_periods%rowtype;
begin
  if auth.uid() is null or not public.is_workspace_admin(target_workspace) then
    raise exception 'Pencatatan pembayaran payroll hanya dapat dilakukan Owner atau Admin.';
  end if;
  select * into period_row
  from public.hr_payroll_periods
  where workspace_id=target_workspace and id=target_period
  for update;
  if not found then raise exception 'Periode payroll tidak ditemukan.'; end if;
  if period_row.status <> 'approved' then raise exception 'Payroll harus disetujui sebelum ditandai dibayar.'; end if;
  if period_row.approved_by = auth.uid() then raise exception 'Penyetuju payroll tidak boleh menjadi pencatat pembayaran payroll yang sama.'; end if;
  update public.hr_payroll_periods
  set status='paid',paid_by=auth.uid(),paid_at=now()
  where workspace_id=target_workspace and id=target_period;
  insert into public.hr_payroll_audit_log(workspace_id,payroll_period_id,event_type,from_status,to_status,actor_id,details)
  values(target_workspace,target_period,'paid','approved','paid',auth.uid(),
    jsonb_build_object('entry_count',period_row.reviewed_entry_count,'gross_amount',period_row.reviewed_gross_amount,
      'deduction_amount',period_row.reviewed_deduction_amount,'net_amount',period_row.reviewed_net_amount));
end;
$$;

create or replace function public.void_workspace_payroll_period(target_workspace uuid, target_period uuid, p_reason text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  period_row public.hr_payroll_periods%rowtype;
  reason_text text := nullif(trim(coalesce(p_reason,'')),'');
begin
  if auth.uid() is null or not public.is_workspace_admin(target_workspace) then
    raise exception 'Pembatalan payroll hanya dapat dilakukan Owner atau Admin.';
  end if;
  if reason_text is null or length(reason_text) < 8 then
    raise exception 'Alasan pembatalan minimal 8 karakter.';
  end if;
  select * into period_row
  from public.hr_payroll_periods
  where workspace_id=target_workspace and id=target_period
  for update;
  if not found then raise exception 'Periode payroll tidak ditemukan.'; end if;
  if period_row.status not in ('draft','review') then raise exception 'Hanya payroll draft/review yang dapat dibatalkan.'; end if;
  update public.hr_payroll_periods
  set status='void',notes=concat_ws(E'\\n',notes,'Pembatalan: ' || reason_text)
  where workspace_id=target_workspace and id=target_period;
  insert into public.hr_payroll_audit_log(workspace_id,payroll_period_id,event_type,from_status,to_status,actor_id,details)
  values(target_workspace,target_period,'voided',period_row.status,'void',auth.uid(),jsonb_build_object('reason',reason_text));
end;
$$;

revoke all on function public.submit_workspace_payroll_period(uuid,uuid) from public, anon;
revoke all on function public.approve_workspace_payroll_period(uuid,uuid) from public, anon;
revoke all on function public.mark_workspace_payroll_period_paid(uuid,uuid) from public, anon;
revoke all on function public.void_workspace_payroll_period(uuid,uuid,text) from public, anon;
grant execute on function public.submit_workspace_payroll_period(uuid,uuid) to authenticated;
grant execute on function public.approve_workspace_payroll_period(uuid,uuid) to authenticated;
grant execute on function public.mark_workspace_payroll_period_paid(uuid,uuid) to authenticated;
grant execute on function public.void_workspace_payroll_period(uuid,uuid,text) to authenticated;

commit;
