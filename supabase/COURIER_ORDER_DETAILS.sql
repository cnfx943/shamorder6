-- =========================================================
-- تحديث shamorder v10: إظهار رقم الزبون + تفاصيل الطلب + الملاحظات للمندوب
-- يُنفّذ مرة واحدة في: Supabase Dashboard → SQL Editor
-- =========================================================

-- 1) السماح للمندوب النشط بقراءة اسم وهاتف العميل لطلبات التوصيل
drop policy if exists profiles_select_courier_assigned on public.profiles;
create policy profiles_select_courier_assigned
  on public.profiles for select
  to authenticated
  using (
    public.current_user_role() = 'courier'
    and exists (
      select 1 from public.orders o
      where o.customer_id = profiles.id
        and (
          o.assigned_driver_id = auth.uid()
          or (
            o.assigned_driver_id is null
            and o.status in ('pending_payment', 'pending_store', 'preparing', 'ready_for_pickup')
          )
        )
    )
  );

-- 2) تحديث دالة الطلبات المتاحة للمندوب لتُرجع رقم الزبون والأصناف بالتفصيل والملاحظات
drop function if exists public.get_available_orders_for_courier();

create function public.get_available_orders_for_courier()
returns table (
  order_id uuid,
  order_no bigint,
  store_id uuid,
  store_name text,
  zone_id text,
  delivery_label text,
  delivery_details text,
  distance_km numeric,
  delivery_fee_syp bigint,
  total_syp bigint,
  payment_method public.payment_method,
  customer_name text,
  customer_phone text,
  customer_note text,
  items_summary text,
  created_at timestamptz
)
language plpgsql
security definer
set search_path = public as $$
begin
  perform public.require_role('courier', 'admin');
  return query
  select
    o.id,
    o.order_no,
    o.store_id,
    s.name,
    o.zone_id,
    o.delivery_label,
    o.delivery_details,
    o.distance_km,
    o.delivery_fee_syp,
    o.total_syp,
    o.payment_method,
    coalesce(p.full_name, 'عميل'),
    coalesce(p.phone, ''),
    coalesce(o.customer_note, ''),
    coalesce((
      select string_agg(oi.quantity || ' × ' || oi.name_snapshot, '، ' order by oi.id)
      from public.order_items oi
      where oi.order_id = o.id
    ), ''),
    o.created_at
  from public.orders o
  join public.stores s on s.id = o.store_id
  left join public.profiles p on p.id = o.customer_id
  where o.status in ('pending_payment', 'pending_store', 'preparing', 'ready_for_pickup')
    and o.assigned_driver_id is null
  order by o.created_at desc;
end $$;

revoke all on function public.get_available_orders_for_courier() from public, anon;
grant execute on function public.get_available_orders_for_courier() to authenticated;
