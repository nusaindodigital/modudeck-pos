-- MODUDECK POS: role-boundary regression for Owner/Admin/Cashier/Warehouse.
-- Uses existing memberships and synthetic records; all writes are rolled back.
-- Requires migrations 020, 021, and 022. Dedicated test DB only.
-- Important: prepare fixtures as the test DB owner, then SET ROLE authenticated
-- before exercising RLS so the assertions reflect real application requests.

begin;

do $role_test$
declare
  v_workspace uuid;
  v_owner uuid;
  v_shift_id uuid;
  v_member record;
  v_members jsonb;
  v_role_count integer;
begin
  -- Fixture discovery and preparation happen before switching to authenticated.
  select m.workspace_id,m.user_id into v_workspace,v_owner
  from public.memberships m
  where m.role='owner'
  order by m.created_at nulls last
  limit 1;

  if v_workspace is null or v_owner is null then
    raise exception 'TEST BLOCKED: owner membership fixture is required.';
  end if;

  select coalesce(
    jsonb_agg(jsonb_build_object('user_id',m.user_id,'role',m.role)
      order by m.role,m.user_id),
    '[]'::jsonb
  )
  into v_members
  from public.memberships m
  where m.workspace_id=v_workspace
    and m.role in ('owner','admin','cashier','warehouse');

  if jsonb_array_length(v_members)=0 then
    raise exception 'TEST BLOCKED: role membership fixtures are required.';
  end if;

  -- Reuse an existing open shift, or create one as Owner before RLS testing.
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

  -- From this point forward, all table operations run under the same
  -- PostgreSQL role used by Supabase requests, with JWT claims switched per user.
  execute 'set local role authenticated';

  for v_member in
    select x.user_id,x.role
    from jsonb_to_recordset(v_members) as x(user_id uuid, role text)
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

    -- The wrapper checks shift validity, then delegates to the legacy
    -- checkout function, which enforces Owner/Admin/Cashier membership.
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

  -- Confirm the shift-opening policy is role-scoped at the database layer.
  if not exists (
    select 1 from pg_policies
    where schemaname='public' and tablename='cash_shifts'
      and policyname='Authorized operators can open workspace shifts'
      and qual is null
      and with_check like '%owner%'
      and with_check like '%admin%'
      and with_check like '%cashier%'
  ) then
    raise exception 'FAIL: cash-shift insert policy does not declare the authorized operator roles.';
  end if;

  raise notice 'PASS: role boundary checked for % existing workspace memberships. Owner/Admin/Cashier may record expenses and checkout; Warehouse is denied.',jsonb_array_length(v_members);
end
$role_test$;

rollback;
