-- ShamOrder v3.7 — Milestone 10: Audited Administrative Management RPCs

create or replace function public.admin_set_store_active(p_store_id uuid, p_is_active boolean)
returns jsonb
language plpgsql
security definer
set search_path = public as $$
declare
  v_uid uuid := auth.uid();
  v_old boolean;
begin
  perform public.require_role('admin');
  select is_active into v_old from public.stores where id = p_store_id for update;
  if not found then
    raise exception 'Store not found';
  end if;
  update public.stores set is_active = coalesce(p_is_active, false) where id = p_store_id;
  perform public.write_audit_log(
    v_uid, 'admin_set_store_active', 'stores', p_store_id::text,
    jsonb_build_object('is_active', v_old),
    jsonb_build_object('is_active', coalesce(p_is_active, false))
  );
  return jsonb_build_object('store_id', p_store_id, 'is_active', coalesce(p_is_active, false));
end $$;
revoke all on function public.admin_set_store_active(uuid, boolean) from public, anon;
grant execute on function public.admin_set_store_active(uuid, boolean) to authenticated;

create or replace function public.admin_update_fee_rule(
  p_zone_id text,
  p_base_fee_syp bigint,
  p_per_km_fee_syp bigint,
  p_min_fee_syp bigint,
  p_max_fee_syp bigint default null,
  p_road_factor numeric default 1.25
)
returns uuid
language plpgsql
security definer
set search_path = public as $$
declare
  v_uid uuid := auth.uid();
  v_new_id uuid;
begin
  perform public.require_role('admin');
  if p_base_fee_syp < 0 or p_per_km_fee_syp < 0 or p_min_fee_syp < 0 then
    raise exception 'Fee values must be non-negative';
  end if;
  if p_max_fee_syp is not null and p_max_fee_syp < p_min_fee_syp then
    raise exception 'max_fee_syp cannot be less than min_fee_syp';
  end if;

  update public.delivery_fee_rules
  set is_active = false, effective_to = now()
  where zone_id = p_zone_id and is_active = true and effective_to is null;

  insert into public.delivery_fee_rules (
    zone_id, base_fee_syp, per_km_fee_syp, min_fee_syp, max_fee_syp, road_factor, effective_from, is_active
  ) values (
    p_zone_id, p_base_fee_syp, p_per_km_fee_syp, p_min_fee_syp, p_max_fee_syp, p_road_factor, now(), true
  ) returning id into v_new_id;

  perform public.write_audit_log(
    v_uid, 'admin_update_fee_rule', 'delivery_fee_rules', v_new_id::text, null,
    jsonb_build_object(
      'zone_id', p_zone_id,
      'base_fee_syp', p_base_fee_syp,
      'per_km_fee_syp', p_per_km_fee_syp,
      'min_fee_syp', p_min_fee_syp,
      'max_fee_syp', p_max_fee_syp,
      'road_factor', p_road_factor
    )
  );
  return v_new_id;
end $$;
revoke all on function public.admin_update_fee_rule(text, bigint, bigint, bigint, bigint, numeric) from public, anon;
grant execute on function public.admin_update_fee_rule(text, bigint, bigint, bigint, bigint, numeric) to authenticated;

create or replace function public.admin_update_shamcash_settings(p_settings jsonb)
returns void
language plpgsql
security definer
set search_path = public as $$
declare
  v_uid uuid := auth.uid();
  v_old jsonb;
begin
  perform public.require_role('admin');
  select value into v_old from public.app_settings where key = 'sham_cash' for update;

  insert into public.app_settings (key, value, updated_by, updated_at)
  values ('sham_cash', coalesce(p_settings, '{}'::jsonb), v_uid, now())
  on conflict (key) do update
    set value = excluded.value, updated_by = v_uid, updated_at = now();

  perform public.write_audit_log(
    v_uid, 'admin_update_shamcash_settings', 'app_settings', 'sham_cash', v_old, p_settings
  );
end $$;
revoke all on function public.admin_update_shamcash_settings(jsonb) from public, anon;
grant execute on function public.admin_update_shamcash_settings(jsonb) to authenticated;

create or replace function public.admin_update_driver_settings(
  p_driver_id uuid,
  p_allow_topup boolean,
  p_max_cash_limit_syp bigint,
  p_max_active_orders int default 3
)
returns void
language plpgsql
security definer
set search_path = public as $$
declare
  v_uid uuid := auth.uid();
begin
  perform public.require_role('admin');
  if p_max_cash_limit_syp < 0 or p_max_active_orders not between 1 and 10 then
    raise exception 'Invalid driver settings';
  end if;

  insert into public.driver_profiles (user_id, allow_topup, max_cash_limit_syp, max_active_orders)
  values (p_driver_id, coalesce(p_allow_topup, false), p_max_cash_limit_syp, p_max_active_orders)
  on conflict (user_id) do update
    set allow_topup = coalesce(p_allow_topup, false),
        max_cash_limit_syp = p_max_cash_limit_syp,
        max_active_orders = p_max_active_orders,
        updated_at = now();

  perform public.write_audit_log(
    v_uid, 'admin_update_driver_settings', 'driver_profiles', p_driver_id::text, null,
    jsonb_build_object(
      'allow_topup', coalesce(p_allow_topup, false),
      'max_cash_limit_syp', p_max_cash_limit_syp,
      'max_active_orders', p_max_active_orders
    )
  );
end $$;
revoke all on function public.admin_update_driver_settings(uuid, boolean, bigint, int) from public, anon;
grant execute on function public.admin_update_driver_settings(uuid, boolean, bigint, int) to authenticated;

create or replace function public.admin_set_user_active(p_user_id uuid, p_is_active boolean)
returns void
language plpgsql
security definer
set search_path = public as $$
declare
  v_uid uuid := auth.uid();
  v_old boolean;
begin
  perform public.require_role('admin');
  if p_user_id = v_uid and not coalesce(p_is_active, false) then
    raise exception 'Admin cannot deactivate own account';
  end if;
  select is_active into v_old from public.profiles where id = p_user_id for update;
  if not found then
    raise exception 'Profile not found';
  end if;
  update public.profiles set is_active = coalesce(p_is_active, false) where id = p_user_id;
  perform public.write_audit_log(
    v_uid, 'admin_set_user_active', 'profiles', p_user_id::text,
    jsonb_build_object('is_active', v_old),
    jsonb_build_object('is_active', coalesce(p_is_active, false))
  );
end $$;
revoke all on function public.admin_set_user_active(uuid, boolean) from public, anon;
grant execute on function public.admin_set_user_active(uuid, boolean) to authenticated;
