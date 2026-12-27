-- =========================================================
-- تحديث shamorder v9: إرجاع صور المطاعم والوجبات + إنشاء مجلد الصور
-- يُنفّذ مرة واحدة في: Supabase Dashboard → SQL Editor
-- =========================================================

-- 1) التأكد من وجود منطقة "الباردة" (بصيغة PostGIS الصحيحة)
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

-- 2) التأكد من وجود عمود image_url للمطاعم والوجبات
alter table public.stores
  add column if not exists image_url text;

alter table public.menu_items
  add column if not exists image_url text;

-- 3) التأكد من وجود باكت menu-images العام وصلاحيات الرفع للمدير والموظفين
insert into storage.buckets (id, name, public)
values ('menu-images', 'menu-images', true)
on conflict (id) do nothing;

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

-- 4) تحديث دالة جلب المطاعم النشطة لتُرجع image_url للمطعم ولكل وجبة
drop function if exists public.get_active_stores_with_coords();

create function public.get_active_stores_with_coords()
returns table (
  id uuid,
  name text,
  type public.store_type,
  zone_id text,
  lat double precision,
  lng double precision,
  rating numeric,
  prep_minutes int,
  badge text,
  is_open boolean,
  commission_rate numeric,
  image_url text,
  menu_items jsonb
)
language sql
stable
security invoker
set search_path = public as $$
  select
    s.id,
    s.name,
    s.type,
    s.zone_id,
    ST_Y(s.location::geometry) as lat,
    ST_X(s.location::geometry) as lng,
    s.rating,
    s.prep_minutes,
    s.badge,
    s.is_open,
    case
      when public.current_user_role() in ('admin', 'accountant')
           or public.is_store_staff(s.id)
      then s.commission_rate
      else null
    end as commission_rate,
    s.image_url,
    coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', m.id,
        'name', m.name,
        'description', m.description,
        'price_syp', m.price_syp,
        'is_available', m.is_available,
        'image_url', m.image_url
      ) order by m.name)
      from public.menu_items m
      where m.store_id = s.id and m.is_available = true and m.is_archived = false
    ), '[]'::jsonb) as menu_items
  from public.stores s
  where s.is_active = true
  order by s.name;
$$;

revoke all on function public.get_active_stores_with_coords() from public;
grant execute on function public.get_active_stores_with_coords() to anon, authenticated;
