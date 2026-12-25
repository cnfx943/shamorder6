-- ShamOrder v5.0 — Public Assets Bucket for ShamCash QR Code (Admin Write, Public Read)
-- Non-destructive migration: preserves all existing rows and buckets.

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values (
  'public-assets',
  'public-assets',
  true,
  5242880, -- 5 MB max
  array['image/jpeg', 'image/png', 'image/webp']
)
on conflict (id) do update
set public = true,
    file_size_limit = 5242880,
    allowed_mime_types = array['image/jpeg', 'image/png', 'image/webp'];

-- Anyone (customers, guests, staff) may read public assets such as ShamCash QR image
drop policy if exists public_assets_read_all on storage.objects;
create policy public_assets_read_all on storage.objects
  for select
  using (bucket_id = 'public-assets');

-- Only active Admin may upload / update / delete public assets
drop policy if exists public_assets_admin_insert on storage.objects;
create policy public_assets_admin_insert on storage.objects
  for insert to authenticated
  with check (
    bucket_id = 'public-assets'
    and public.current_user_role() = 'admin'
  );

drop policy if exists public_assets_admin_update on storage.objects;
create policy public_assets_admin_update on storage.objects
  for update to authenticated
  using (
    bucket_id = 'public-assets'
    and public.current_user_role() = 'admin'
  )
  with check (
    bucket_id = 'public-assets'
    and public.current_user_role() = 'admin'
  );

drop policy if exists public_assets_admin_delete on storage.objects;
create policy public_assets_admin_delete on storage.objects
  for delete to authenticated
  using (
    bucket_id = 'public-assets'
    and public.current_user_role() = 'admin'
  );
