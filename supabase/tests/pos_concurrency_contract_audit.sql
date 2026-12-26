-- MODUDECK POS: concurrency-lock contract audit.
-- Verifies critical mutation paths retain row locks and deterministic lock order.
-- This is a static contract check, not a substitute for a multi-session stress test.

do $concurrency$
declare
  v_checkout text;
  v_checkout_legacy text;
  v_close text;
  v_void text;
  v_correct text;
  v_expense_guard text;
begin
  v_checkout := lower(pg_get_functiondef('public.create_pos_sale(uuid,jsonb,numeric,text,numeric,uuid)'::regprocedure));
  v_checkout_legacy := lower(pg_get_functiondef('public.create_pos_sale(uuid,jsonb,numeric,text,numeric)'::regprocedure));
  v_close := lower(pg_get_functiondef('public.close_cash_shift(uuid,numeric,text)'::regprocedure));
  v_void := lower(pg_get_functiondef('public.void_pos_sale(uuid,text)'::regprocedure));
  v_correct := lower(pg_get_functiondef('public.correct_closed_shift_sale(uuid,text,boolean)'::regprocedure));
  v_expense_guard := lower(pg_get_functiondef('public.enforce_expense_shift_integrity()'::regprocedure));

  if position('for update' in v_checkout)=0 then
    raise exception 'FAIL: checkout does not lock its active shift.';
  end if;
  if position('for update' in v_checkout_legacy)=0
     or position('order by (value->>''product_id'')' in v_checkout_legacy)=0 then
    raise exception 'FAIL: checkout does not lock products in deterministic product_id order.';
  end if;
  if position('for update' in v_close)=0 then
    raise exception 'FAIL: shift close does not lock the shift row.';
  end if;
  if position('for update' in v_void)=0 then
    raise exception 'FAIL: sale void does not lock sale/shift rows.';
  end if;
  if position('for update' in v_correct)=0 then
    raise exception 'FAIL: closed-shift correction does not lock sale/shift rows.';
  end if;
  if position('for update' in v_expense_guard)=0 then
    raise exception 'FAIL: expense-to-shift validation does not lock the shift row.';
  end if;

  raise notice 'PASS: checkout, shift close, sale void, closed-shift correction, and expense validation retain row-lock contracts.';
end
$concurrency$;
