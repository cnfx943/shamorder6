-- =========================================================
-- تحديث shamorder: إضافة منطقة الباردة + دعم صور المطاعم والوجبات
-- يُنفّذ مرة واحدة في: Supabase Dashboard → SQL Editor
-- =========================================================

-- 1) إضافة منطقة "الباردة" قريبة من صحنايا (بصيغة PostGIS الصحيحة)
insert into public.zones (id, name_ar, center, radius_meters, boundary, color_hex)
values (
  'albarida',
  'الباردة',
  ST_SetSRID(ST_MakePoint(36.2350, 33.4200), 4326)::geography,
  1600,
  ST_Buffer(ST_SetSRID(ST_MakePoint(36.2350, 33.4200), 4326)::geography, 1600),
  '#0EA5E9'
)
on conflict (id) do nothing;

-- 2) إضافة عمود صورة اختياري للمطاعم والوجبات
alter table public.stores
  add column if not exists image_url text;

alter table public.menu_items
  add column if not exists image_url text;

-- 3) إنشاء مجلد تخزين عام (Storage Bucket) لصور المطاعم والوجبات
insert into storage.buckets (id, name, public)
values ('menu-images', 'menu-images', true)
on conflict (id) do nothing;

-- 4) صلاحيات القراءة للجميع، والرفع/التعديل/الحذف للمدير وأصحاب المتاجر
drop policy if exists "menu_images_public_read" on storage.objects;
create policy "menu_images_public_read"
  on storage.objects for select
  using (bucket_id = 'menu-images');

drop policy if exists "menu_images_staff_write" on storage.objects;
create policy "menu_images_staff_write"
  on storage.objects for insert
  to authenticated
  with check (
    bucket_id = 'menu-images'
    and exists (
      select 1 from public.profiles p
      where p.id = auth.uid()
        and p.is_active = true
        and p.role in ('admin', 'store_owner', 'store_employee')
    )
  );

drop policy if exists "menu_images_staff_update" on storage.objects;
create policy "menu_images_staff_update"
  on storage.objects for update
  to authenticated
  using (
    bucket_id = 'menu-images'
    and exists (
      select 1 from public.profiles p
      where p.id = auth.uid()
        and p.is_active = true
        and p.role in ('admin', 'store_owner', 'store_employee')
    )
  );

drop policy if exists "menu_images_staff_delete" on storage.objects;
create policy "menu_images_staff_delete"
  on storage.objects for delete
  to authenticated
  using (
    bucket_id = 'menu-images'
    and exists (
      select 1 from public.profiles p
      where p.id = auth.uid()
        and p.is_active = true
        and p.role in ('admin', 'store_owner', 'store_employee')
    )
  );
