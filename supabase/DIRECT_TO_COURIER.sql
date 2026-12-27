-- =========================================================
-- تحديث shamorder: إظهار الطلبات الجديدة مباشرة عند المندوب
-- بدون الحاجة لموافقة المطعم أو المدير مسبقاً
-- يُنفّذ مرة واحدة في: Supabase Dashboard → SQL Editor
-- (لا يحتاج إعادة بناء APK — يعمل فوراً!)
-- =========================================================

-- 1) السماح بانتقال الطلب مباشرةً إلى on_the_way عند استلامه من المندوب
create or replace function public.is_valid_order_transition(
  p_from public.order_status,
  p_to public.order_status
)
returns boolean
language sql
immutable as $$
  select case p_from
    when 'pending_payment'  then p_to in ('pending_store', 'on_the_way', 'rejected', 'cancelled')
    when 'pending_store'    then p_to in ('preparing', 'on_the_way', 'rejected', 'cancelled')
    when 'preparing'        then p_to in ('ready_for_pickup', 'on_the_way', 'cancelled')
    when 'ready_for_pickup' then p_to in ('on_the_way', 'cancelled')
    when 'on_the_way'       then p_to in ('delivered', 'ready_for_pickup', 'cancelled')
    else false
  end;
$$;

-- 2) إظهار كل الطلبات غير المستلمة فوراً للمندوب (من لحظة إنشاء الطلب)
create or replace function public.get_available_orders_for_courier()
returns table (
  order_id uuid,
  order_no bigint,
  store_id uuid,
  store_name text,
  zone_id text,
  delivery_label text,
  distance_km numeric,
  delivery_fee_syp bigint,
  payment_method public.payment_method,
  created_at timestamptz
)
language plpgsql
security definer
set search_path = public as $$
begin
  perform public.require_role('courier', 'admin');
  return query
  select
    o.id, o.order_no, o.store_id, s.name, o.zone_id,
    o.delivery_label, o.distance_km, o.delivery_fee_syp,
    o.payment_method, o.created_at
  from public.orders o
  join public.stores s on s.id = o.store_id
  where o.status in ('pending_payment', 'pending_store', 'preparing', 'ready_for_pickup')
    and o.assigned_driver_id is null
  order by o.created_at desc;
end $$;

revoke all on function public.get_available_orders_for_courier() from public, anon;
grant execute on function public.get_available_orders_for_courier() to authenticated;

-- 3) السماح للمندوب باستلام أي طلب جديد فوراً (مع الحفاظ على منع استلام نفس الطلب مرتين)
create or replace function public.claim_order(p_order_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public as $$
declare
  v_uid uuid := auth.uid();
  v_role public.user_role;
  v_ord public.orders%rowtype;
  v_prev_status public.order_status;
  v_dp public.driver_profiles%rowtype;
  v_active_count int := 0;
  v_cash_due bigint := 0;
begin
  v_role := public.require_role('courier', 'admin');

  select * into v_ord from public.orders where id = p_order_id for update;
  if not found then
    raise exception 'Order not found';
  end if;

  if v_ord.status not in ('pending_payment', 'pending_store', 'preparing', 'ready_for_pickup')
     or v_ord.assigned_driver_id is not null then
    raise exception 'Order is not available for pickup';
  end if;

  v_prev_status := v_ord.status;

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
  values (p_order_id, v_uid, v_prev_status, 'on_the_way', 'Claimed directly by driver');

  perform public.write_audit_log(
    v_uid, 'claim_order', 'orders', p_order_id::text,
    jsonb_build_object('status', v_prev_status),
    jsonb_build_object('status', 'on_the_way', 'driver_id', v_uid)
  );

  return jsonb_build_object('order_id', p_order_id, 'status', 'on_the_way', 'driver_id', v_uid);
end $$;

revoke all on function public.claim_order(uuid) from public, anon;
grant execute on function public.claim_order(uuid) to authenticated;
