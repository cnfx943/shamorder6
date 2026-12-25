-- =====================================================================
-- ShamOrder 0020 — Critical security fixes
-- =====================================================================
-- 1) protect_profile_sensitive_columns was SECURITY DEFINER, so inside it
--    current_user was always the function owner (postgres) and the guard
--    NEVER fired: any signed-in user could `update profiles set role='admin'`.
--    It is now SECURITY INVOKER, so current_user is the real caller role
--    (authenticated / anon). Definer RPCs run as the owner and still pass.
-- 2) The guard now also protects the id-card review columns and the
--    live-location / duty columns, which must only change through RPCs.
-- 3) handle_new_auth_user no longer silently skips profile creation.
-- 4) set_staff_duty_status / record_staff_location duty semantics fixed.
-- =====================================================================

-- ---------- 1 + 2: working column guard ----------
create or replace function public.protect_profile_sensitive_columns()
returns trigger
language plpgsql
security invoker
set search_path = public as $$
begin
  -- Direct client writes come in as 'authenticated' or 'anon'. SECURITY DEFINER
  -- RPCs (owner = postgres) and service_role (edge functions) are trusted.
  if current_user in ('authenticated', 'anon') then
    if new.id is distinct from old.id then
      raise exception 'Forbidden: cannot modify id';
    end if;
    if new.role is distinct from old.role then
      raise exception 'Forbidden: cannot modify role';
    end if;
    if new.phone is distinct from old.phone then
      raise exception 'Forbidden: cannot modify verified phone';
    end if;
    if new.is_active is distinct from old.is_active then
      raise exception 'Forbidden: cannot modify is_active';
    end if;
    if new.anonymized_at is distinct from old.anonymized_at then
      raise exception 'Forbidden: cannot modify anonymized_at';
    end if;
    if new.id_card_path is distinct from old.id_card_path
       or new.id_card_status is distinct from old.id_card_status
       or new.id_card_uploaded_at is distinct from old.id_card_uploaded_at
       or new.id_card_reviewed_by is distinct from old.id_card_reviewed_by
       or new.id_card_reviewed_at is distinct from old.id_card_reviewed_at
       or new.id_card_rejection_reason is distinct from old.id_card_rejection_reason then
      raise exception 'Forbidden: ID card fields are managed by the system';
    end if;
    if new.is_on_duty is distinct from old.is_on_duty
       or new.last_location is distinct from old.last_location
       or new.last_location_at is distinct from old.last_location_at then
      raise exception 'Forbidden: duty and location are managed by the system';
    end if;
  end if;
  new.updated_at := now();
  return new;
end $$;

drop trigger if exists trg_protect_profile_columns on public.profiles;
create trigger trg_protect_profile_columns
  before update on public.profiles
  for each row execute function public.protect_profile_sensitive_columns();

-- Same class of bug: block clients from writing driver_profiles directly
-- (location / online flag are written only by record_staff_location /
-- set_staff_duty_status, which are SECURITY DEFINER).
create or replace function public.protect_driver_profile_columns()
returns trigger
language plpgsql
security invoker
set search_path = public as $$
begin
  if current_user in ('authenticated', 'anon') then
    if new.user_id is distinct from old.user_id
       or new.allow_topup is distinct from old.allow_topup
       or new.max_cash_limit_syp is distinct from old.max_cash_limit_syp
       or new.is_online is distinct from old.is_online
       or new.last_location is distinct from old.last_location
       or new.last_location_at is distinct from old.last_location_at then
      raise exception 'Forbidden: driver fields are managed by the system';
    end if;
  end if;
  return new;
end $$;

drop trigger if exists trg_protect_driver_profile_columns on public.driver_profiles;
create trigger trg_protect_driver_profile_columns
  before update on public.driver_profiles
  for each row execute function public.protect_driver_profile_columns();

-- Defence in depth: column-level privileges for direct client updates.
revoke update on public.profiles from authenticated;
grant update (full_name) on public.profiles to authenticated;

-- ---------- 3: signup trigger never leaves an auth user without a profile ----------
-- Email sign-up without OTP: the phone comes from user metadata (declared by
-- the user, NOT verified). Customers keep this unverified phone; admins can
-- see it. If the phone is missing / malformed / already taken we still create
-- the profile with a unique placeholder so the user is never locked out;
-- the app asks them to fix the number afterwards.
create or replace function public.handle_new_auth_user()
returns trigger
language plpgsql
security definer
set search_path = public as $$
declare
  v_phone text;
  v_name text;
begin
  v_phone := nullif(btrim(coalesce(new.phone, new.raw_user_meta_data->>'phone', '')), '');
  v_name := coalesce(nullif(btrim(new.raw_user_meta_data->>'full_name'), ''), 'مستخدم شام أوردر');

  if v_phone is null
     or v_phone !~ '^\+9639[0-9]{8}$'
     or exists (select 1 from public.profiles p where p.phone = v_phone) then
    -- Unique placeholder in valid format so constraints hold: +9639 + 8 digits
    -- derived from the user id. Collisions are retried below.
    v_phone := '+9639' || lpad(((('x' || substr(md5(new.id::text), 1, 7))::bit(28)::int) % 100000000)::text, 8, '0');
  end if;

  begin
    insert into public.profiles (id, phone, full_name, role, is_active)
    values (new.id, v_phone, v_name, 'customer', true)
    on conflict (id) do nothing;
  exception when unique_violation then
    -- extremely rare placeholder collision: fall back to a random one
    insert into public.profiles (id, phone, full_name, role, is_active)
    values (
      new.id,
      '+9639' || lpad((floor(random() * 100000000))::bigint::text, 8, '0'),
      v_name, 'customer', true
    )
    on conflict (id) do nothing;
  end;
  return new;
end $$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function public.handle_new_auth_user();

-- ---------- 4: duty semantics ----------
-- record_staff_location used to force is_on_duty = true on every ping, so a
-- late ping after "going off duty" silently put the user back on duty.
-- Now a ping is only accepted while the staff member is on duty.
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
  v_on_duty boolean;
  v_point geography(point, 4326);
begin
  if v_uid is null then
    raise exception 'Authentication required' using errcode = '42501';
  end if;
  if v_role is null or v_role not in ('courier', 'store_owner', 'store_employee', 'accountant', 'admin') then
    raise exception 'Only staff accounts can share live location' using errcode = '42501';
  end if;

  if not public.check_rate_limit('staff_location', 10, 60) then
    raise exception 'Location update rate limit exceeded';
  end if;

  if p_lat is null or p_lng is null
     or p_lat not between 32.0 and 37.5
     or p_lng not between 35.5 and 42.5 then
    raise exception 'Coordinates outside supported Syria bounds';
  end if;
  if p_accuracy is not null and p_accuracy < 0 then
    raise exception 'Invalid GPS accuracy';
  end if;

  select is_on_duty into v_on_duty from public.profiles where id = v_uid;
  if not coalesce(v_on_duty, false) then
    -- ignore late pings after the user went off duty (not an error)
    return jsonb_build_object('ok', true, 'recorded', false, 'reason', 'off_duty');
  end if;

  v_point := ST_SetSRID(ST_MakePoint(p_lng, p_lat), 4326)::geography;

  update public.profiles
  set last_location = v_point,
      last_location_at = now(),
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

-- Going off duty also clears the stored position (privacy: no stale tracking).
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
  if v_role is null or v_role not in ('courier', 'store_owner', 'store_employee', 'accountant', 'admin') then
    raise exception 'Only staff accounts can set duty status' using errcode = '42501';
  end if;

  update public.profiles
  set is_on_duty = v_duty,
      last_location = case when v_duty then last_location else null end,
      last_location_at = case when v_duty then last_location_at else null end,
      updated_at = now()
  where id = v_uid;

  if v_role = 'courier' then
    insert into public.driver_profiles (user_id, is_online, updated_at)
    values (v_uid, v_duty, now())
    on conflict (user_id) do update
      set is_online = v_duty,
          last_location = case when v_duty then public.driver_profiles.last_location else null end,
          last_location_at = case when v_duty then public.driver_profiles.last_location_at else null end,
          updated_at = now();
  end if;

  return jsonb_build_object('ok', true, 'is_on_duty', v_duty);
end $$;
revoke all on function public.set_staff_duty_status(boolean) from public, anon;
grant execute on function public.set_staff_duty_status(boolean) to authenticated;

-- Hardening of the 0017 RPC: NULL role must not slip through `not in (...)`.
create or replace function public.record_employee_id_upload(p_path text)
returns jsonb
language plpgsql
security definer
set search_path = public as $$
declare
  v_uid uuid := auth.uid();
  v_role public.user_role := public.current_user_role();
begin
  if v_uid is null then
    raise exception 'Authentication required' using errcode = '42501';
  end if;
  if v_role is null or v_role not in ('courier', 'store_owner', 'store_employee', 'accountant') then
    raise exception 'Only employees can upload an ID card' using errcode = '42501';
  end if;
  if p_path is null or btrim(p_path) = '' or split_part(p_path, '/', 1) <> v_uid::text then
    raise exception 'Invalid ID card storage path';
  end if;

  update public.profiles
  set id_card_path = btrim(p_path),
      id_card_status = 'pending',
      id_card_uploaded_at = now(),
      id_card_reviewed_by = null,
      id_card_reviewed_at = null,
      id_card_rejection_reason = null
  where id = v_uid;

  insert into public.audit_logs (actor_id, action, target_table, target_id, new_data)
  values (v_uid, 'employee_id_uploaded', 'profiles', v_uid::text, jsonb_build_object('path', btrim(p_path)));

  return jsonb_build_object('ok', true, 'id_card_path', btrim(p_path), 'id_card_status', 'pending');
end $$;
revoke all on function public.record_employee_id_upload(text) from public, anon;
grant execute on function public.record_employee_id_upload(text) to authenticated;

-- Storage policy: a NULL role must not pass the `in (...)` check either.
drop policy if exists employee_ids_upload_own on storage.objects;
create policy employee_ids_upload_own on storage.objects
  for insert to authenticated
  with check (
    bucket_id = 'employee-ids'
    and (storage.foldername(name))[1] = auth.uid()::text
    and coalesce(public.current_user_role()::text, '') in ('courier', 'store_owner', 'store_employee', 'accountant')
  );

-- END 0020
