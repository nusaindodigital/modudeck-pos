-- MODUDECK POS - Migration 008
-- Formal correction for completed sales belonging to CLOSED shifts.
-- Closed shift snapshots remain immutable. The correction is recorded in the
-- transaction audit log and stock is restored atomically.

begin;

create or replace function public.correct_closed_shift_sale(
  p_sale_id uuid,
  p_reason text,
  p_refund_confirmed boolean
) returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  sale_row public.sales%rowtype;
  shift_row public.cash_shifts%rowtype;
  item_row record;
begin
  if auth.uid() is null then
    raise exception 'Silakan login terlebih dahulu.';
  end if;

  if nullif(trim(coalesce(p_reason, '')), '') is null then
    raise exception 'Alasan koreksi wajib diisi.';
  end if;

  if coalesce(p_refund_confirmed, false) is not true then
    raise exception 'Konfirmasi pengembalian dana wajib diberikan sebelum koreksi.';
  end if;

  select * into sale_row
  from public.sales
  where id = p_sale_id
  for update;

  if not found then
    raise exception 'Transaksi tidak ditemukan.';
  end if;

  if not exists (
    select 1
    from public.memberships m
    where m.workspace_id = sale_row.workspace_id
      and m.user_id = auth.uid()
      and m.role in ('owner', 'admin')
  ) then
    raise exception 'Hanya owner atau admin yang dapat melakukan koreksi transaksi.';
  end if;

  if sale_row.status <> 'completed' then
    raise exception 'Transaksi sudah dikoreksi atau tidak berstatus aktif.';
  end if;

  if sale_row.shift_id is null then
    raise exception 'Transaksi tanpa relasi shift tidak dapat dikoreksi melalui prosedur ini.';
  end if;

  select * into shift_row
  from public.cash_shifts
  where id = sale_row.shift_id
    and workspace_id = sale_row.workspace_id
  for update;

  if not found or shift_row.status <> 'closed' then
    raise exception 'Prosedur ini hanya untuk transaksi dari shift yang sudah ditutup.';
  end if;

  -- Restore stock once, atomically with the correction.
  for item_row in
    select product_id, sum(quantity)::integer as quantity
    from public.sale_items
    where sale_id = sale_row.id
    group by product_id
    order by product_id
  loop
    update public.products
    set stock = stock + item_row.quantity,
        updated_at = now()
    where id = item_row.product_id
      and workspace_id = sale_row.workspace_id;

    if not found then
      raise exception 'Produk pada transaksi tidak ditemukan; koreksi dibatalkan.';
    end if;
  end loop;

  update public.sales
  set status = 'voided',
      voided_at = now(),
      voided_by = auth.uid(),
      void_reason = trim(p_reason)
  where id = sale_row.id
    and status = 'completed';

  if not found then
    raise exception 'Status transaksi berubah. Koreksi dibatalkan.';
  end if;

  insert into public.transaction_audit_log
    (workspace_id, entity_type, entity_id, action, reason, performed_by, details)
  values
    (
      sale_row.workspace_id,
      'sale',
      sale_row.id,
      'void',
      trim(p_reason),
      auth.uid(),
      jsonb_build_object(
        'correction_type', 'closed_shift_formal_correction',
        'invoice_no', sale_row.invoice_no,
        'total', sale_row.total,
        'payment_method', sale_row.payment_method,
        'shift_id', sale_row.shift_id,
        'shift_status_at_correction', shift_row.status,
        'shift_closed_at', shift_row.closed_at,
        'shift_expected_cash_snapshot', shift_row.expected_cash,
        'shift_counted_cash_snapshot', shift_row.counted_cash,
        'shift_cash_difference_snapshot', shift_row.cash_difference,
        'refund_confirmed_by_operator', true,
        'stock_restored', true
      )
    );

  return jsonb_build_object(
    'sale_id', sale_row.id,
    'invoice_no', sale_row.invoice_no,
    'status', 'voided',
    'correction_type', 'closed_shift_formal_correction',
    'stock_restored', true,
    'closed_shift_snapshot_changed', false,
    'refund_confirmed', true
  );
end;
$$;

revoke all on function public.correct_closed_shift_sale(uuid, text, boolean)
  from public, anon;
grant execute on function public.correct_closed_shift_sale(uuid, text, boolean)
  to authenticated;

commit;
