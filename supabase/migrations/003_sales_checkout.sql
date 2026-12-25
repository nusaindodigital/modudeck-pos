-- MODUDECK POS V1: sales and atomic checkout
-- Run once in Supabase SQL Editor after 002_products.sql.

create table if not exists public.sales (
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references public.workspaces(id) on delete cascade,
  invoice_no text not null,
  subtotal numeric(14,2) not null check (subtotal >= 0),
  discount numeric(14,2) not null default 0 check (discount >= 0),
  total numeric(14,2) not null check (total >= 0),
  payment_method text not null check (payment_method in ('cash','qris','transfer','debit')),
  paid_amount numeric(14,2) not null check (paid_amount >= total),
  change_amount numeric(14,2) not null default 0 check (change_amount >= 0),
  created_by uuid not null references auth.users(id),
  created_at timestamptz not null default now(),
  unique(workspace_id, invoice_no)
);
create index if not exists sales_workspace_created_idx on public.sales(workspace_id, created_at desc);

create table if not exists public.sale_items (
  id uuid primary key default gen_random_uuid(),
  sale_id uuid not null references public.sales(id) on delete cascade,
  product_id uuid not null references public.products(id),
  product_name text not null,
  sku text,
  quantity integer not null check (quantity > 0),
  unit_price numeric(14,2) not null check (unit_price >= 0),
  unit_cost numeric(14,2) not null check (unit_cost >= 0),
  line_total numeric(14,2) not null check (line_total >= 0)
);
create index if not exists sale_items_sale_idx on public.sale_items(sale_id);

alter table public.sales enable row level security;
alter table public.sale_items enable row level security;

drop policy if exists "Members can read workspace sales" on public.sales;
create policy "Members can read workspace sales" on public.sales
for select to authenticated using (public.is_workspace_member(workspace_id));

drop policy if exists "Members can read workspace sale items" on public.sale_items;
create policy "Members can read workspace sale items" on public.sale_items
for select to authenticated using (
  exists (select 1 from public.sales s where s.id = sale_id and public.is_workspace_member(s.workspace_id))
);

grant select on public.sales, public.sale_items to authenticated;

create or replace function public.create_pos_sale(
  p_workspace_id uuid,
  p_items jsonb,
  p_discount numeric default 0,
  p_payment_method text default 'cash',
  p_paid_amount numeric default 0
) returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  item jsonb;
  product_row public.products%rowtype;
  qty integer;
  subtotal_value numeric(14,2) := 0;
  discount_value numeric(14,2) := greatest(coalesce(p_discount,0),0);
  total_value numeric(14,2);
  paid_value numeric(14,2) := greatest(coalesce(p_paid_amount,0),0);
  sale_id_value uuid;
  invoice_value text;
  line_value numeric(14,2);
  sale_item_count integer := 0;
begin
  if auth.uid() is null then raise exception 'Silakan login terlebih dahulu.'; end if;
  if not exists (
    select 1 from public.memberships m
    where m.workspace_id = p_workspace_id and m.user_id = auth.uid()
      and m.role in ('owner','admin','cashier')
  ) then raise exception 'Akun tidak memiliki akses transaksi di toko ini.'; end if;
  if jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) = 0 then
    raise exception 'Keranjang masih kosong.';
  end if;
  if p_payment_method not in ('cash','qris','transfer','debit') then
    raise exception 'Metode pembayaran tidak dikenal.';
  end if;
  if exists (
    select 1 from jsonb_array_elements(p_items) as entry(value)
    group by entry.value->>'product_id' having count(*) > 1
  ) then
    raise exception 'Produk yang sama tidak boleh muncul lebih dari sekali di keranjang.';
  end if;
  if discount_value < 0 then raise exception 'Diskon tidak valid.'; end if;

  -- Lock products in a stable order to avoid overselling under concurrent checkout.
  for item in
    select value from jsonb_array_elements(p_items)
    order by (value->>'product_id')
  loop
    if (item->>'quantity') !~ '^[1-9][0-9]*$' then
      raise exception 'Jumlah produk harus bilangan bulat positif.';
    end if;
    qty := (item->>'quantity')::integer;
    select * into product_row from public.products
      where id = (item->>'product_id')::uuid and workspace_id = p_workspace_id and is_active = true
      for update;
    if not found then raise exception 'Produk tidak ditemukan atau tidak aktif.'; end if;
    if product_row.stock < qty then
      raise exception 'Stok % tidak cukup. Tersedia: %.', product_row.name, product_row.stock;
    end if;
    subtotal_value := subtotal_value + product_row.price * qty;
    sale_item_count := sale_item_count + 1;
  end loop;

  if discount_value > subtotal_value then raise exception 'Diskon tidak boleh melebihi subtotal.'; end if;
  total_value := subtotal_value - discount_value;
  if p_payment_method <> 'cash' and paid_value = 0 then paid_value := total_value; end if;
  if paid_value < total_value then raise exception 'Jumlah pembayaran belum mencukupi.'; end if;

  invoice_value := 'MD-' || to_char(clock_timestamp() at time zone 'Asia/Jakarta','YYMMDD-HH24MISS') || '-' || upper(substr(replace(gen_random_uuid()::text,'-',''),1,5));
  insert into public.sales(workspace_id,invoice_no,subtotal,discount,total,payment_method,paid_amount,change_amount,created_by)
  values(p_workspace_id,invoice_value,subtotal_value,discount_value,total_value,p_payment_method,paid_value,
    case when p_payment_method='cash' then paid_value-total_value else 0 end,auth.uid())
  returning id into sale_id_value;

  for item in select value from jsonb_array_elements(p_items) loop
    qty := (item->>'quantity')::integer;
    select * into product_row from public.products
      where id = (item->>'product_id')::uuid and workspace_id = p_workspace_id and is_active = true
      for update;
    line_value := product_row.price * qty;
    insert into public.sale_items(sale_id,product_id,product_name,sku,quantity,unit_price,unit_cost,line_total)
    values(sale_id_value,product_row.id,product_row.name,product_row.sku,qty,product_row.price,product_row.cost,line_value);
    update public.products set stock = stock - qty, updated_at = now()
      where id = product_row.id and workspace_id = p_workspace_id;
  end loop;

  return jsonb_build_object(
    'sale_id',sale_id_value,'invoice_no',invoice_value,'subtotal',subtotal_value,
    'discount',discount_value,'total',total_value,'payment_method',p_payment_method,
    'paid_amount',paid_value,'change_amount',case when p_payment_method='cash' then paid_value-total_value else 0 end,
    'item_count',sale_item_count
  );
end;
$$;

revoke all on function public.create_pos_sale(uuid,jsonb,numeric,text,numeric) from public;
grant execute on function public.create_pos_sale(uuid,jsonb,numeric,text,numeric) to authenticated;
