-- =========================================================
-- التتبع الحي لموقع المندوب عبر GPS لطلبات shamorder
-- يُنفّذ مرة واحدة في: Supabase Dashboard → SQL Editor
-- =========================================================

create or replace function public.get_order_courier_location(p_order_id text)
returns table (
  driver_id uuid,
  driver_name text,
  lat double precision,
  lng double precision,
  last_location_at timestamptz
)
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_uid uuid := auth.uid();
  v_order public.orders%rowtype;
  v_allowed boolean := false;
begin
  if v_uid is null then
    return;
  end if;

  select *
    into v_order
    from public.orders o
   where o.id::text = p_order_id
   limit 1;

  if not found or v_order.assigned_driver_id is null then
    return;
  end if;

  select (
    v_order.customer_id = v_uid
    or v_order.assigned_driver_id = v_uid
    or exists (
      select 1 from public.profiles p
      where p.id = v_uid and p.is_active = true and p.role = 'admin'
    )
    or exists (
      select 1 from public.store_members sm
      where sm.store_id = v_order.store_id and sm.user_id = v_uid
    )
  ) into v_allowed;

  if not coalesce(v_allowed, false) then
    return;
  end if;

  return query
  select
    p.id as driver_id,
    p.full_name as driver_name,
    case
      when p.last_location is not null then ST_Y(p.last_location::geometry)
      when dp.last_location is not null then ST_Y(dp.last_location::geometry)
      else null
    end as lat,
    case
      when p.last_location is not null then ST_X(p.last_location::geometry)
      when dp.last_location is not null then ST_X(dp.last_location::geometry)
      else null
    end as lng,
    greatest(p.last_location_at, dp.last_location_at) as last_location_at
  from public.profiles p
  left join public.driver_profiles dp on dp.user_id = p.id
  where p.id = v_order.assigned_driver_id
    and (p.last_location is not null or dp.last_location is not null);
end;
$$;

revoke all on function public.get_order_courier_location(text) from public, anon;
grant execute on function public.get_order_courier_location(text) to authenticated;
