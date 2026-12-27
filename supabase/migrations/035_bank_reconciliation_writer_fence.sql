-- MODUDECK POS 035: serialize journal mutations with bank reconciliation finalization.
-- The reconciliation row is the synchronization point: writers take FOR SHARE;
-- finalization/reopen take FOR UPDATE. This closes the draft-read/finalize race.
begin;

create or replace function public.guard_closed_accounting_period_journal()
returns trigger language plpgsql security definer set search_path=''
as $$
declare
  v_entry_date date;
  v_period_status text;
  v_reconciliation_status text;
begin
  if tg_table_name='journal_entries' then
    if tg_op in ('UPDATE','DELETE') then
      select p.status into v_period_status
      from public.accounting_periods p
      where p.workspace_id=old.workspace_id
        and old.entry_date between p.period_start and p.period_end
      for share;
      if v_period_status='closed' then
        raise exception 'Periode akuntansi asal sudah ditutup. Jurnal tidak dapat dipindahkan atau diubah.';
      end if;

      -- Lock every matching reconciliation, including draft rows. Finalization
      -- takes FOR UPDATE on the same row and must wait for this writer to finish.
      v_reconciliation_status:=null;
      select r.status into v_reconciliation_status
      from public.journal_lines jl
      join public.accounting_bank_reconciliations r
        on r.workspace_id=jl.workspace_id and r.account_id=jl.account_id
      where jl.workspace_id=old.workspace_id
        and jl.journal_entry_id=old.id
        and old.entry_date between r.period_start and r.period_end
      limit 1 for share of r;
      if v_reconciliation_status='reconciled' then
        raise exception 'Jurnal terkait rekonsiliasi bank final. Buka kembali rekonsiliasi terlebih dahulu.';
      end if;
    end if;

    if tg_op in ('INSERT','UPDATE') then
      v_period_status:=null;
      select p.status into v_period_status
      from public.accounting_periods p
      where p.workspace_id=new.workspace_id
        and new.entry_date between p.period_start and p.period_end
      for share;
      if v_period_status='closed' then
        raise exception 'Periode akuntansi sudah ditutup. Jurnal pada periode ini tidak dapat diubah.';
      end if;

      -- On an UPDATE, also fence the destination date/account range. On INSERT
      -- the journal lines trigger performs this check once its account is known.
      if tg_op='UPDATE' then
        v_reconciliation_status:=null;
        select r.status into v_reconciliation_status
        from public.journal_lines jl
        join public.accounting_bank_reconciliations r
          on r.workspace_id=jl.workspace_id and r.account_id=jl.account_id
        where jl.workspace_id=new.workspace_id
          and jl.journal_entry_id=new.id
          and new.entry_date between r.period_start and r.period_end
        limit 1 for share of r;
        if v_reconciliation_status='reconciled' then
          raise exception 'Jurnal tujuan terkait rekonsiliasi bank final. Buka kembali rekonsiliasi terlebih dahulu.';
        end if;
      end if;
    end if;
  else
    if tg_op in ('UPDATE','DELETE') then
      select je.entry_date into v_entry_date
      from public.journal_entries je
      where je.id=old.journal_entry_id and je.workspace_id=old.workspace_id;

      v_period_status:=null;
      select p.status into v_period_status
      from public.accounting_periods p
      where p.workspace_id=old.workspace_id
        and v_entry_date between p.period_start and p.period_end
      for share;
      if v_period_status='closed' then
        raise exception 'Periode akuntansi asal sudah ditutup. Mutasi jurnal tidak dapat diubah.';
      end if;

      v_reconciliation_status:=null;
      select r.status into v_reconciliation_status
      from public.journal_entries je
      join public.accounting_bank_reconciliations r
        on r.workspace_id=je.workspace_id and r.account_id=old.account_id
      where je.id=old.journal_entry_id and je.workspace_id=old.workspace_id
        and je.entry_date between r.period_start and r.period_end
      limit 1 for share of r;
      if v_reconciliation_status='reconciled' then
        raise exception 'Mutasi bank sudah direkonsiliasi. Buka kembali rekonsiliasi terlebih dahulu.';
      end if;
    end if;

    if tg_op in ('INSERT','UPDATE') then
      select je.entry_date into v_entry_date
      from public.journal_entries je
      where je.id=new.journal_entry_id and je.workspace_id=new.workspace_id;

      v_period_status:=null;
      select p.status into v_period_status
      from public.accounting_periods p
      where p.workspace_id=new.workspace_id
        and v_entry_date between p.period_start and p.period_end
      for share;
      if v_period_status='closed' then
        raise exception 'Periode akuntansi sudah ditutup. Mutasi jurnal tidak dapat diubah.';
      end if;

      v_reconciliation_status:=null;
      select r.status into v_reconciliation_status
      from public.journal_entries je
      join public.accounting_bank_reconciliations r
        on r.workspace_id=je.workspace_id and r.account_id=new.account_id
      where je.id=new.journal_entry_id and je.workspace_id=new.workspace_id
        and je.entry_date between r.period_start and r.period_end
      limit 1 for share of r;
      if v_reconciliation_status='reconciled' then
        raise exception 'Mutasi bank sudah direkonsiliasi. Buka kembali rekonsiliasi terlebih dahulu.';
      end if;
    end if;
  end if;

  if tg_op='DELETE' then return old; end if;
  return new;
end;
$$;

revoke all on function public.guard_closed_accounting_period_journal() from public,anon,authenticated;

commit;
