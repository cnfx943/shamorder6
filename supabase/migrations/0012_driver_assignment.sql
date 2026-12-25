-- ShamOrder v3.7 — Milestone 6: Driver Assignment Eligibility, Concurrency Safety & Admin Dispatch

alter table public.driver_profiles
  add column if not exists max_active_orders int not null default 3 check (max_active_orders between 1 and 10);

create or replace function public.set_driver_online_status(p_is_online boolean)
returns jsonb
language plpgsql
security definer
set search_path = public as $$
declare
  v_uid uuid := auth.uid();
begin
  perform public.require_role('courier');
  insert into public.driver_profiles (user_id, is_online)
  values (v_uid, coalesce(p_is_online, false))
  on conflict (user_id) do update
    set is_online = coalesce(p_is_online, false), updated_at = now();

  perform public.write_audit_log(
    v_uid, 'set_driver_online_status', 'driver_profiles', v_uid::text, null,
    jsonb_build_object('is_online', coalesce(p_is_online, false))
  );
  return jsonb_build_object('driver_id', v_uid, 'is_online', coalesce(p_is_online, false));
end $$;
revoke all on function public.set_driver_online_status(boolean) from public, anon;
grant execute on function public.set_driver_online_status(boolean) to authenticated;

create or replace function public.claim_order(p_order_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public as $$
declare
  v_uid uuid := auth.uid();
  v_role public.user_role;
  v_ord public.orders%rowtype;
  v_dp public.driver_profiles%rowtype;
  v_active_count int := 0;
  v_cash_due bigint := 0;
begin
  v_role := public.require_role('courier', 'admin');

  select * into v_ord from public.orders where id = p_order_id for update;
  if not found then
    raise exception 'Order not found';
  end if;
  if v_ord.status <> 'ready_for_pickup' or v_ord.assigned_driver_id is not null then
    raise exception 'Order is not available for pickup';
  end if;

  if v_role = 'courier' then
    select * into v_dp from public.driver_profiles where user_id = v_uid for update;
    if not found or not v_dp.is_online then
      raise exception 'Driver must be online to claim orders';
    end if;

    select count(*) into v_active_count
    from public.delivery_assignments
    where driver_id = v_uid and status = 'accepted';
    if v_active_count >= v_dp.max_active_orders then
      raise exception 'Driver active order limit reached';
    end if;

    if v_ord.payment_method = 'cash_on_delivery' then
      select coalesce(cash_due_syp, 0) into v_cash_due
      from public.driver_balances
      where driver_id = v_uid;
      if coalesce(v_cash_due, 0) + v_ord.total_syp > v_dp.max_cash_limit_syp then
        raise exception 'COD cash limit exceeded; please settle cash before claiming';
      end if;
    end if;
  end if;

  insert into public.delivery_assignments (order_id, driver_id, status, assigned_by)
  values (p_order_id, v_uid, 'accepted', v_uid);

  update public.orders
  set assigned_driver_id = v_uid, status = 'on_the_way'
  where id = p_order_id;

  insert into public.order_history (order_id, actor_id, from_status, to_status, note)
  values (p_order_id, v_uid, 'ready_for_pickup', 'on_the_way', 'Claimed by driver');

  perform public.write_audit_log(
    v_uid, 'claim_order', 'orders', p_order_id::text,
    jsonb_build_object('status', 'ready_for_pickup'),
    jsonb_build_object('status', 'on_the_way', 'driver_id', v_uid)
  );

  return jsonb_build_object('order_id', p_order_id, 'status', 'on_the_way', 'driver_id', v_uid);
end $$;
revoke all on function public.claim_order(uuid) from public, anon;
grant execute on function public.claim_order(uuid) to authenticated;

create or replace function public.admin_assign_driver(
  p_order_id uuid,
  p_driver_id uuid,
  p_reason text default 'Manual dispatch'
)
returns jsonb
language plpgsql
security definer
set search_path = public as $$
declare
  v_uid uuid := auth.uid();
  v_ord public.orders%rowtype;
  v_driver_role public.user_role;
begin
  perform public.require_role('admin');

  select role into v_driver_role from public.profiles where id = p_driver_id and is_active = true;
  if v_driver_role is distinct from 'courier' then
    raise exception 'Target user is not an active courier';
  end if;

  select * into v_ord from public.orders where id = p_order_id for update;
  if not found or v_ord.status not in ('ready_for_pickup', 'on_the_way') then
    raise exception 'Order cannot be assigned in current status';
  end if;

  update public.delivery_assignments
  set status = 'released', ended_at = now(), reason = coalesce(btrim(p_reason), 'Reassigned by admin')
  where order_id = p_order_id and status in ('offered', 'accepted');

  insert into public.delivery_assignments (order_id, driver_id, status, assigned_by, reason)
  values (p_order_id, p_driver_id, 'accepted', v_uid, coalesce(btrim(p_reason), 'Manual dispatch'));

  update public.orders
  set assigned_driver_id = p_driver_id, status = 'on_the_way'
  where id = p_order_id;

  insert into public.order_history (order_id, actor_id, from_status, to_status, note)
  values (p_order_id, v_uid, v_ord.status, 'on_the_way', coalesce(btrim(p_reason), 'Manual dispatch'));

  perform public.write_audit_log(
    v_uid, 'admin_assign_driver', 'orders', p_order_id::text,
    jsonb_build_object('assigned_driver_id', v_ord.assigned_driver_id, 'status', v_ord.status),
    jsonb_build_object('assigned_driver_id', p_driver_id, 'status', 'on_the_way')
  );

  return jsonb_build_object('order_id', p_order_id, 'driver_id', p_driver_id, 'status', 'on_the_way');
end $$;
revoke all on function public.admin_assign_driver(uuid, uuid, text) from public, anon;
grant execute on function public.admin_assign_driver(uuid, uuid, text) to authenticated;

create or replace function public.release_order_assignment(
  p_order_id uuid,
  p_reason text default 'Released by admin'
)
returns jsonb
language plpgsql
security definer
set search_path = public as $$
declare
  v_uid uuid := auth.uid();
  v_ord public.orders%rowtype;
begin
  perform public.require_role('admin');

  select * into v_ord from public.orders where id = p_order_id for update;
  if not found or v_ord.status <> 'on_the_way' then
    raise exception 'Only on_the_way orders can be released';
  end if;

  update public.delivery_assignments
  set status = 'released', ended_at = now(), reason = coalesce(btrim(p_reason), 'Released by admin')
  where order_id = p_order_id and status in ('offered', 'accepted');

  update public.orders
  set assigned_driver_id = null, status = 'ready_for_pickup'
  where id = p_order_id;

  insert into public.order_history (order_id, actor_id, from_status, to_status, note)
  values (p_order_id, v_uid, 'on_the_way', 'ready_for_pickup', coalesce(btrim(p_reason), 'Released by admin'));

  perform public.write_audit_log(
    v_uid, 'release_order_assignment', 'orders', p_order_id::text,
    jsonb_build_object('assigned_driver_id', v_ord.assigned_driver_id, 'status', 'on_the_way'),
    jsonb_build_object('assigned_driver_id', null, 'status', 'ready_for_pickup')
  );

  return jsonb_build_object('order_id', p_order_id, 'status', 'ready_for_pickup');
end $$;
revoke all on function public.release_order_assignment(uuid, text) from public, anon;
grant execute on function public.release_order_assignment(uuid, text) to authenticated;
