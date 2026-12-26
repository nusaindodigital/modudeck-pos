-- Product images for MODUDECK POS
alter table public.products add column if not exists image_url text;

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('product-images', 'product-images', true, 5242880, array['image/jpeg','image/png','image/webp'])
on conflict (id) do update set public = true, file_size_limit = 5242880, allowed_mime_types = array['image/jpeg','image/png','image/webp'];

drop policy if exists "Workspace members can view product images" on storage.objects;
create policy "Workspace members can view product images"
on storage.objects for select to authenticated
using (bucket_id = 'product-images' and public.is_workspace_member((storage.foldername(name))[1]::uuid));

drop policy if exists "Workspace admins can upload product images" on storage.objects;
create policy "Workspace admins can upload product images"
on storage.objects for insert to authenticated
with check (bucket_id = 'product-images' and public.is_workspace_admin((storage.foldername(name))[1]::uuid));

drop policy if exists "Workspace admins can update product images" on storage.objects;
create policy "Workspace admins can update product images"
on storage.objects for update to authenticated
using (bucket_id = 'product-images' and public.is_workspace_admin((storage.foldername(name))[1]::uuid))
with check (bucket_id = 'product-images' and public.is_workspace_admin((storage.foldername(name))[1]::uuid));

drop policy if exists "Workspace admins can delete product images" on storage.objects;
create policy "Workspace admins can delete product images"
on storage.objects for delete to authenticated
using (bucket_id = 'product-images' and public.is_workspace_admin((storage.foldername(name))[1]::uuid));
