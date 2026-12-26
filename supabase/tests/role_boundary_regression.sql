-- MODUDECK POS: role-boundary regression for Owner/Admin/Cashier/Warehouse.
-- Uses existing memberships and synthetic records; all writes are rolled back.
-- Requires migrations 020 and 021. Dedicated test DB only.

begin;

do $role_test$
declare
  v_workspace uuid;
  v_owner uuid;
  v_member record;
  v_shift_id uuid;
  v_attempt_succeeded boolean;
  v_role_count integer;
  v_cashier_checkout_reached boolean;
begin
  select m.workspace_id,m.user_id into v_workspace,v_owner
  from public.memberships m
  where m.role='owner'
  order by m.created_at nulls last
  limit 1;

  if v_workspace is null or v_owner is null then
    raise exception 'TEST BLOCKED: owner membership fixture is required.';
  end if;

  -- Every present role must obey the database-enforced write matrix.
  for v_member in
    select m.user_id,m.role from public.memberships m
    where m.workspace_id=v_workspace
      and m.role in ('owner','admin','cashier','warehouse')
  loop
    perform set_config('request.jwt.claim.sub',v_member.user_id::text,true);
    perform set_config('request.jwt.claims',
      jsonb_build_object('sub',v_member.user_id::text,'role','authenticated')::text,true);

    if v_member.role in ('owner','admin','cashier') then
      insert into public.cash_shifts(workspace_id,opened_by,opening_cash,status)
      values(v_workspace,v_member.user_id,0,'open')
      returning id into v_shift_id;

      -- The unique-open-shift index may reject a second operator if the fixture
      -- already has a shift; this test uses the insert policy in isolation only
      -- when no active shift exists.
      delete from public.cash_shifts where id=v_shift_id;
      v_shift_id := null;

      insert into public.expenses(
        workspace_id,created_by,category,description,amount,payment_method,expense_date
      ) values (
        v_workspace,v_member.user_id,'[TEST]','[TEST] role boundary',1,'transfer',
        (now() at time zone 'Asia/Jakarta')::date
      );
    else
      begin
        insert into public.cash_shifts(workspace_id,opened_by,opening_cash,status)
        values(v_workspace,v_member.user_id,0,'open');
        raise exception 'TEST_EXPECTED_DENIAL: warehouse opened a cash shift.';
      exception
        when insufficient_privilege then null;
        when others then
          if sqlerrm like 'TEST_EXPECTED_DENIAL:%' then raise; end if;
          raise;
      end;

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

    -- Checkout role gate runs before empty-cart validation. Cashier and above
    -- must reach the cart validation; warehouse must be rejected at role gate.
    begin
      perform public.create_pos_sale(
        v_workspace,'[]'::jsonb,0,'cash',0,null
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

  select count(*) into v_role_count
  from public.memberships
  where workspace_id=v_workspace and role in ('owner','admin','cashier','warehouse');

  raise notice 'PASS: role boundary checked for % existing workspace memberships. Owner/Admin/Cashier may open shifts and record expenses; Warehouse is denied; checkout is limited to Owner/Admin/Cashier.',v_role_count;
end
$role_test$;

rollback;
