-- ShamOrder v4.2 — Live Employee & Courier Location Tracking (On-Duty, Admin-Only Read)
-- Non-destructive migration: preserves all existing rows in public.profiles and driver_profiles.

-- 1) Add optional duty & latest location columns to public.profiles
alter table public.profiles
  add column if not exists is_on_duty boolean not null default false,
  add column if not exists last_location geography(point, 4326),
  add column if not exists last_location_at timestamptz;

create index if not exists idx_profiles_last_location
  on public.profiles using gist (last_location);

-- 2) RPC: employee toggles duty status (syncs driver_profiles.is_online for couriers)
create or replace function public.set_staff_duty_status(p_on_duty boolean)
returns jsonb
language plpgsql
security definer
set search_path = public as $$
declare
  v_uid uuid := auth.uid();
  v_role public.user_role := public.current_user_role();
  v_duty boolean := coalesce(p_on_duty, false);
begin
  if v_uid is null then
    raise exception 'Authentication required' using errcode = '42501';
  end if;
  if v_role not in ('courier', 'store_owner', 'store_employee', 'accountant', 'admin') then
    raise exception 'Only staff accounts can set duty status' using errcode = '42501';
  end if;

  update public.profiles
  set is_on_duty = v_duty,
      updated_at = now()
  where id = v_uid;

  if v_role = 'courier' then
    insert into public.driver_profiles (user_id, is_online, updated_at)
    values (v_uid, v_duty, now())
    on conflict (user_id) do update
      set is_online = v_duty, updated_at = now();
  end if;

  return jsonb_build_object('ok', true, 'is_on_duty', v_duty);
end $$;
revoke all on function public.set_staff_duty_status(boolean) from public, anon;
grant execute on function public.set_staff_duty_status(boolean) to authenticated;

-- 3) RPC: employee records own current GPS location (bounded to Syria & rate-limited)
create or replace function public.record_staff_location(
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
  v_role public.user_role := public.current_user_role();
  v_point geography(point, 4326);
begin
  if v_uid is null then
    raise exception 'Authentication required' using errcode = '42501';
  end if;
  if v_role not in ('courier', 'store_owner', 'store_employee', 'accountant', 'admin') then
    raise exception 'Only staff accounts can share live location' using errcode = '42501';
  end if;

  if not public.check_rate_limit('staff_location', 10, 60) then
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

  v_point := ST_SetSRID(ST_MakePoint(p_lng, p_lat), 4326)::geography;

  update public.profiles
  set last_location = v_point,
      last_location_at = now(),
      is_on_duty = true,
      updated_at = now()
  where id = v_uid;

  if v_role = 'courier' then
    insert into public.driver_profiles (user_id, last_location, last_location_at, is_online, updated_at)
    values (v_uid, v_point, now(), true, now())
    on conflict (user_id) do update
      set last_location = v_point,
          last_location_at = now(),
          updated_at = now();
  end if;

  return jsonb_build_object('ok', true, 'recorded', true);
end $$;
revoke all on function public.record_staff_location(double precision, double precision, real) from public, anon;
grant execute on function public.record_staff_location(double precision, double precision, real) to authenticated;

-- 4) RPC: admin retrieves latest positions for all employees & couriers
create or replace function public.admin_get_staff_locations()
returns table (
  id uuid,
  full_name text,
  phone text,
  role public.user_role,
  is_on_duty boolean,
  lat double precision,
  lng double precision,
  last_location_at timestamptz,
  active_orders_count bigint
)
language plpgsql
stable
security definer
set search_path = public as $$
begin
  if public.current_user_role() <> 'admin' then
    raise exception 'Admin access required' using errcode = '42501';
  end if;

  return query
  select
    p.id,
    p.full_name,
    p.phone,
    p.role,
    coalesce(p.is_on_duty, false) or coalesce(dp.is_online, false) as is_on_duty,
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
    greatest(p.last_location_at, dp.last_location_at) as last_location_at,
    (
      select count(*) from public.orders o
      where o.assigned_driver_id = p.id
        and o.status = 'on_the_way'
    ) as active_orders_count
  from public.profiles p
  left join public.driver_profiles dp on dp.user_id = p.id
  where p.role in ('courier', 'store_owner', 'store_employee', 'accountant')
    and p.is_active = true
  order by
    is_on_duty desc,
    last_location_at desc nulls last,
    p.full_name asc;
end $$;
revoke all on function public.admin_get_staff_locations() from public, anon;
grant execute on function public.admin_get_staff_locations() to authenticated;
