-- MODUDECK POS: role-boundary regression for Owner/Admin/Cashier/Warehouse.
-- Uses existing memberships and synthetic records; all writes are rolled back.
-- Requires migrations 020 and 021. Dedicated test DB only.

begin;

do $role_test$
declare
  v_workspace uuid;
  v_owner uuid;
  v_shift_id uuid;
  v_member record;
  v_role_count integer;
  v_opening_actor uuid;
begin
  select m.workspace_id,m.user_id into v_workspace,v_owner
  from public.memberships m
  where m.role='owner'
  order by m.created_at nulls last
  limit 1;

  if v_workspace is null or v_owner is null then
    raise exception 'TEST BLOCKED: owner membership fixture is required.';
  end if;

  -- Reuse an existing open shift for checkout role-gate tests. If none exists,
  -- create one synthetic shift as Owner; the transaction rollback removes it.
  select id into v_shift_id
  from public.cash_shifts
  where workspace_id=v_workspace and status='open'
  limit 1;

  if v_shift_id is null then
    perform set_config('request.jwt.claim.sub',v_owner::text,true);
    perform set_config('request.jwt.claims',
      jsonb_build_object('sub',v_owner::text,'role','authenticated')::text,true);
    insert into public.cash_shifts(workspace_id,opened_by,opening_cash,status)
    values(v_workspace,v_owner,0,'open')
    returning id into v_shift_id;
  end if;

  for v_member in
    select m.user_id,m.role from public.memberships m
    where m.workspace_id=v_workspace
      and m.role in ('owner','admin','cashier','warehouse')
  loop
    perform set_config('request.jwt.claim.sub',v_member.user_id::text,true);
    perform set_config('request.jwt.claims',
      jsonb_build_object('sub',v_member.user_id::text,'role','authenticated')::text,true);

    if v_member.role in ('owner','admin','cashier') then
      insert into public.expenses(
        workspace_id,created_by,category,description,amount,payment_method,expense_date
      ) values (
        v_workspace,v_member.user_id,'[TEST]','[TEST] role boundary',1,'transfer',
        (now() at time zone 'Asia/Jakarta')::date
      );
    else
      begin
        insert into public.expenses(
          workspace_id,created_by,category,description,amount,payment_method,expense_date
        ) values (
          v_workspace,v_member.user_id,'[TEST]','[TEST] warehouse expense denial',1,'transfer',
          (now() at time zone 'Asia/Jakarta')::date
        );
        raise exception 'TEST_EXPECTED_DENIAL: warehouse created an expense.';
      exception
        when insufficient_privilege then null;
        when others then
          if sqlerrm like 'TEST_EXPECTED_DENIAL:%' then raise; end if;
          raise;
      end;
    end if;

    -- The six-argument wrapper checks shift validity, then delegates to the
    -- legacy checkout which enforces owner/admin/cashier role membership.
    begin
      perform public.create_pos_sale(
        v_workspace,'[]'::jsonb,0,'cash',0,v_shift_id
      );
      raise exception 'FAIL: empty checkout unexpectedly succeeded.';
    exception
      when others then
        if v_member.role in ('owner','admin','cashier') then
          if position('Keranjang masih kosong' in sqlerrm)=0 then
            raise exception 'FAIL: % did not pass checkout role gate; got: %',v_member.role,sqlerrm;
          end if;
        else
          if position('Akun tidak memiliki akses transaksi' in sqlerrm)=0 then
            raise exception 'FAIL: warehouse checkout rejection mismatch: %',sqlerrm;
          end if;
        end if;
    end;
  end loop;

  -- Verify warehouse cannot open a shift when such a member exists.
  select user_id into v_opening_actor
  from public.memberships
  where workspace_id=v_workspace and role='warehouse'
  limit 1;

  if v_opening_actor is not null then
    perform set_config('request.jwt.claim.sub',v_opening_actor::text,true);
    perform set_config('request.jwt.claims',
      jsonb_build_object('sub',v_opening_actor::text,'role','authenticated')::text,true);
    begin
      insert into public.cash_shifts(workspace_id,opened_by,opening_cash,status)
      values(v_workspace,v_opening_actor,0,'open');
      raise exception 'TEST_EXPECTED_DENIAL: warehouse opened a cash shift.';
    exception
      when insufficient_privilege then null;
      when others then
        if sqlerrm like 'TEST_EXPECTED_DENIAL:%' then raise; end if;
        raise;
    end;
  end if;

  select count(*) into v_role_count
  from public.memberships
  where workspace_id=v_workspace and role in ('owner','admin','cashier','warehouse');

  raise notice 'PASS: role boundary checked for % existing workspace memberships. Owner/Admin/Cashier may record expenses and checkout; Warehouse is denied; Warehouse shift opening is denied when a Warehouse fixture exists.',v_role_count;
end
$role_test$;

rollback;
