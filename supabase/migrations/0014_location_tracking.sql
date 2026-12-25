-- ShamOrder v3.7 — Milestone 8: Live Location Tracking RPCs (bounded, rate-limited, privacy-safe)

create or replace function public.record_driver_location(
  p_order_id uuid,
  p_lat double precision,
  p_lng double precision,
  p_accuracy real default null
)
returns jsonb
language plpgsql
security definer
set search_path = public as $$
declare
  v_uid uuid := auth.uid();
  v_ord public.orders%rowtype;
  v_point geography(point, 4326);
begin
  perform public.require_role('courier', 'admin');

  if not public.check_rate_limit('driver_location', 20, 60) then
    raise exception 'Location update rate limit exceeded';
  end if;

  -- Syria / Greater Damascus geographic bounds check
  if p_lat is null or p_lng is null
     or p_lat not between 32.0 and 37.5
     or p_lng not between 35.5 and 42.5 then
    raise exception 'Coordinates outside supported Syria bounds';
  end if;
  if p_accuracy is not null and p_accuracy < 0 then
    raise exception 'Invalid GPS accuracy';
  end if;

  select * into v_ord from public.orders where id = p_order_id;
  if not found or v_ord.status <> 'on_the_way' or v_ord.assigned_driver_id <> v_uid then
    raise exception 'Forbidden or order is not actively in transit';
  end if;

  v_point := ST_SetSRID(ST_MakePoint(p_lng, p_lat), 4326)::geography;

  insert into public.driver_location_updates (order_id, driver_id, point, accuracy_meters)
  values (p_order_id, v_uid, v_point, p_accuracy);

  update public.driver_profiles
  set last_location = v_point, last_location_at = now(), updated_at = now()
  where user_id = v_uid;

  return jsonb_build_object('recorded', true, 'order_id', p_order_id);
end $$;
revoke all on function public.record_driver_location(uuid, double precision, double precision, real) from public, anon;
grant execute on function public.record_driver_location(uuid, double precision, double precision, real) to authenticated;

create or replace function public.get_order_latest_location(p_order_id uuid)
returns table (
  lat double precision,
  lng double precision,
  accuracy_meters real,
  recorded_at timestamptz
)
language plpgsql
stable
security definer
set search_path = public as $$
declare
  v_uid uuid := auth.uid();
  v_role public.user_role;
  v_ord public.orders%rowtype;
begin
  if v_uid is null then
    raise exception 'Authentication required';
  end if;
  v_role := public.current_user_role();
  select * into v_ord from public.orders where id = p_order_id;
  if not found then
    return;
  end if;

  if not (
    v_role = 'admin'
    or v_ord.assigned_driver_id = v_uid
    or (v_ord.customer_id = v_uid and v_ord.status = 'on_the_way')
  ) then
    raise exception 'Forbidden: location access denied';
  end if;

  return query
  select
    ST_Y(d.point::geometry) as lat,
    ST_X(d.point::geometry) as lng,
    d.accuracy_meters,
    d.recorded_at
  from public.driver_location_updates d
  where d.order_id = p_order_id
  order by d.recorded_at desc
  limit 1;
end $$;
revoke all on function public.get_order_latest_location(uuid) from public, anon;
grant execute on function public.get_order_latest_location(uuid) to authenticated;
