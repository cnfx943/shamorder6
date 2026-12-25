-- ShamOrder v3.2 — Complete Atomic RPCs (with PostGIS lat/lng extraction, delivery_assignments, immutable ledger, and strict REVOKE/GRANT)

-- ============== READ-ONLY CATALOG RPCs (extract PostGIS lat/lng) ==============
create or replace function public.get_zones_with_coords()
returns table (
  id text,
  name_ar text,
  lat double precision,
  lng double precision,
  radius_meters double precision,
  color_hex text
)
language sql
stable
security invoker
set search_path = public as $$
  select
    z.id,
    z.name_ar,
    ST_Y(z.center::geometry) as lat,
    ST_X(z.center::geometry) as lng,
    z.radius_meters,
    z.color_hex
  from public.zones z
  where z.is_active = true
  order by z.name_ar;
$$;
revoke all on function public.get_zones_with_coords() from public;
grant execute on function public.get_zones_with_coords() to anon, authenticated;

create or replace function public.get_active_stores_with_coords()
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
    s.commission_rate,
    coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', m.id,
        'name', m.name,
        'description', m.description,
        'price_syp', m.price_syp,
        'is_available', m.is_available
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

-- ============== 1. PLACE ORDER ==============
create or replace function public.place_order(
  p_client_request_id uuid,
  p_store_id uuid,
  p_delivery_lat double precision,
  p_delivery_lng double precision,
  p_delivery_label text,
  p_customer_note text,
  p_payment_method public.payment_method,
  p_payment_ref text,
  p_receipt_path text,
  p_items jsonb,
  p_delivery_address_id uuid default null,
  p_delivery_details text default ''
)
returns jsonb
language plpgsql
security definer
set search_path = public as $$
declare
  v_uid uuid := auth.uid();
  v_role public.user_role;
  v_existing public.orders%rowtype;
  v_store public.stores%rowtype;
  v_fee_rule public.delivery_fee_rules%rowtype;
  v_dest geography(point, 4326);
  v_zone_id text;
  v_distance_km numeric(6,2);
  v_subtotal bigint := 0;
  v_delivery_fee bigint := 0;
  v_commission bigint := 0;
  v_store_net bigint := 0;
  v_total bigint := 0;
  v_order_id uuid;
  v_payment_id uuid;
  v_status public.order_status;
  v_pay_status public.payment_status;
  v_elem jsonb;
  v_menu public.menu_items%rowtype;
  v_qty int;
  v_clean_ref text;
begin
  if v_uid is null then
    raise exception 'Authentication required';
  end if;
  select role into v_role from public.profiles where id = v_uid and is_active = true;
  if v_role is distinct from 'customer' then
    raise exception 'Forbidden: only customers can place orders';
  end if;

  -- Idempotency check
  select * into v_existing from public.orders where client_request_id = p_client_request_id;
  if found then
    return jsonb_build_object('order_id', v_existing.id, 'order_no', v_existing.order_no, 'duplicate', true);
  end if;

  if p_items is null or jsonb_array_length(p_items) = 0 then
    raise exception 'Order items cannot be empty';
  end if;

  select * into v_store from public.stores where id = p_store_id and is_active = true and is_open = true;
  if not found then
    raise exception 'Store is closed or unavailable';
  end if;

  v_dest := ST_SetSRID(ST_MakePoint(p_delivery_lng, p_delivery_lat), 4326)::geography;
  select z.id into v_zone_id
  from public.zones z
  where z.is_active = true and ST_DWithin(z.center, v_dest, z.radius_meters)
  order by ST_Distance(z.center, v_dest) asc
  limit 1;
  if v_zone_id is null then
    raise exception 'Delivery location is outside Damascus coverage zones';
  end if;

  select * into v_fee_rule
  from public.delivery_fee_rules
  where zone_id = v_zone_id and is_active = true and effective_to is null
  limit 1;
  if not found then
    raise exception 'Delivery fee rule not configured for zone %', v_zone_id;
  end if;

  v_distance_km := round((ST_Distance(v_store.location, v_dest) / 1000.0 * v_fee_rule.road_factor)::numeric, 2);
  v_delivery_fee := greatest(
    v_fee_rule.min_fee_syp,
    v_fee_rule.base_fee_syp + round(v_distance_km * v_fee_rule.per_km_fee_syp)::bigint
  );
  if v_fee_rule.max_fee_syp is not null then
    v_delivery_fee := least(v_delivery_fee, v_fee_rule.max_fee_syp);
  end if;

  -- Recompute subtotal from DB prices (never trust client prices)
  for v_elem in select * from jsonb_array_elements(p_items) loop
    v_qty := coalesce((v_elem->>'quantity')::int, 0);
    if v_qty <= 0 or v_qty > 99 then
      raise exception 'Invalid quantity';
    end if;
    select * into v_menu
    from public.menu_items
    where id = (v_elem->>'menu_item_id')::uuid
      and store_id = p_store_id
      and is_available = true
      and is_archived = false;
    if not found then
      raise exception 'Menu item unavailable';
    end if;
    v_subtotal := v_subtotal + (v_menu.price_syp * v_qty);
  end loop;

  v_commission := round((v_subtotal * v_store.commission_rate / 100.0)::numeric)::bigint;
  v_store_net := v_subtotal - v_commission;
  v_total := v_subtotal + v_delivery_fee;

  if p_payment_method = 'sham_cash' then
    v_clean_ref := lower(regexp_replace(coalesce(p_payment_ref, ''), '\s+', '', 'g'));
    if char_length(v_clean_ref) < 4 then
      raise exception 'Valid ShamCash reference is required';
    end if;
    v_status := 'pending_payment';
    v_pay_status := 'pending_verification';
  else
    v_status := 'pending_store';
    v_pay_status := 'cash_pending';
  end if;

  insert into public.orders (
    client_request_id, customer_id, store_id, zone_id, delivery_address_id,
    status, payment_method, delivery_point, delivery_label, delivery_details, customer_note,
    distance_km, subtotal_syp, delivery_fee_syp,
    commission_rate_snapshot, commission_syp, store_net_syp, total_syp
  ) values (
    p_client_request_id, v_uid, p_store_id, v_zone_id, p_delivery_address_id,
    v_status, p_payment_method, v_dest, btrim(p_delivery_label), coalesce(p_delivery_details, ''), coalesce(p_customer_note, ''),
    v_distance_km, v_subtotal, v_delivery_fee,
    v_store.commission_rate, v_commission, v_store_net, v_total
  ) returning id into v_order_id;

  -- Snapshot items
  for v_elem in select * from jsonb_array_elements(p_items) loop
    v_qty := (v_elem->>'quantity')::int;
    select * into v_menu from public.menu_items where id = (v_elem->>'menu_item_id')::uuid;
    insert into public.order_items (
      order_id, menu_item_id, name_snapshot, description_snapshot,
      unit_price_snapshot, quantity, line_total_snapshot
    ) values (
      v_order_id, v_menu.id, v_menu.name, v_menu.description,
      v_menu.price_syp, v_qty, v_menu.price_syp * v_qty
    );
  end loop;

  insert into public.payments (order_id, method, amount_syp, status)
  values (v_order_id, p_payment_method, v_total, v_pay_status)
  returning id into v_payment_id;

  if p_payment_method = 'sham_cash' then
    insert into public.sham_cash_references (payment_id, transfer_ref, receipt_path)
    values (v_payment_id, btrim(p_payment_ref), p_receipt_path);
  end if;

  insert into public.order_history (order_id, actor_id, from_status, to_status, note)
  values (v_order_id, v_uid, null, v_status, 'Order placed');

  insert into public.audit_logs (actor_id, action, target_table, target_id, new_data)
  values (v_uid, 'place_order', 'orders', v_order_id::text, jsonb_build_object('total_syp', v_total, 'status', v_status));

  return jsonb_build_object(
    'order_id', v_order_id,
    'status', v_status,
    'subtotal_syp', v_subtotal,
    'delivery_fee_syp', v_delivery_fee,
    'total_syp', v_total
  );
end $$;
revoke all on function public.place_order(uuid, uuid, double precision, double precision, text, text, public.payment_method, text, text, jsonb, uuid, text) from public, anon;
grant execute on function public.place_order(uuid, uuid, double precision, double precision, text, text, public.payment_method, text, text, jsonb, uuid, text) to authenticated;

-- ============== 2. VERIFY SHAM CASH ==============
create or replace function public.verify_shamcash_payment(
  p_order_id uuid,
  p_approved boolean,
  p_reason text default ''
)
returns jsonb
language plpgsql
security definer
set search_path = public as $$
declare
  v_uid uuid := auth.uid();
  v_role public.user_role;
  v_ord public.orders%rowtype;
  v_pay public.payments%rowtype;
  v_next public.order_status;
begin
  select role into v_role from public.profiles where id = v_uid and is_active = true;
  if v_role not in ('accountant', 'admin') then
    raise exception 'Forbidden: accountant or admin role required';
  end if;

  select * into v_ord from public.orders where id = p_order_id for update;
  if not found or v_ord.status <> 'pending_payment' then
    raise exception 'Order not awaiting payment verification';
  end if;
  select * into v_pay from public.payments where order_id = p_order_id for update;

  if p_approved then
    v_next := 'pending_store';
    update public.payments set status = 'verified', verified_by = v_uid, verified_at = now() where id = v_pay.id;
    update public.sham_cash_references set is_verified = true, verified_by = v_uid, verified_at = now() where payment_id = v_pay.id;
    update public.orders set status = v_next where id = p_order_id;
  else
    v_next := 'rejected';
    update public.payments set status = 'rejected', rejection_reason = p_reason, verified_by = v_uid, verified_at = now() where id = v_pay.id;
    update public.orders set status = v_next, rejection_reason = p_reason where id = p_order_id;
  end if;

  insert into public.order_history (order_id, actor_id, from_status, to_status, note)
  values (p_order_id, v_uid, 'pending_payment', v_next, coalesce(p_reason, ''));

  insert into public.notifications (user_id, type, title, body, data)
  values (
    v_ord.customer_id,
    'payment_update',
    case when p_approved then 'تم تأكيد دفع شام كاش' else 'تم رفض حوالة شام كاش' end,
    case when p_approved then 'تم تحويل طلبك إلى المتجر للقبول والتحضير.' else coalesce(p_reason, 'يرجى مراجعة رقم الحوالة.') end,
    jsonb_build_object('order_id', p_order_id)
  );

  return jsonb_build_object('order_id', p_order_id, 'status', v_next);
end $$;
revoke all on function public.verify_shamcash_payment(uuid, boolean, text) from public, anon;
grant execute on function public.verify_shamcash_payment(uuid, boolean, text) to authenticated;

-- ============== 3. STORE RESPOND & MARK READY ==============
create or replace function public.store_respond_order(
  p_order_id uuid,
  p_accept boolean,
  p_prep_minutes int default null,
  p_reason text default ''
)
returns jsonb
language plpgsql
security definer
set search_path = public as $$
declare
  v_uid uuid := auth.uid();
  v_role public.user_role;
  v_ord public.orders%rowtype;
  v_next public.order_status;
  v_prep int;
begin
  select role into v_role from public.profiles where id = v_uid and is_active = true;
  select * into v_ord from public.orders where id = p_order_id for update;
  if not found or v_ord.status <> 'pending_store' then
    raise exception 'Order is not waiting for store response';
  end if;
  if v_role <> 'admin' and not public.is_store_staff(v_ord.store_id) then
    raise exception 'Forbidden: not authorized for this store';
  end if;

  if p_accept then
    v_prep := coalesce(p_prep_minutes, 20);
    if v_prep < 5 or v_prep > 180 then
      raise exception 'prep_minutes must be between 5 and 180';
    end if;
    v_next := 'preparing';
    update public.orders set status = v_next, prep_minutes = v_prep where id = p_order_id;
  else
    v_next := 'rejected';
    update public.orders set status = v_next, rejection_reason = p_reason where id = p_order_id;
  end if;

  insert into public.order_history (order_id, actor_id, from_status, to_status, note)
  values (p_order_id, v_uid, 'pending_store', v_next, coalesce(p_reason, ''));

  return jsonb_build_object('order_id', p_order_id, 'status', v_next);
end $$;
revoke all on function public.store_respond_order(uuid, boolean, int, text) from public, anon;
grant execute on function public.store_respond_order(uuid, boolean, int, text) to authenticated;

create or replace function public.store_mark_ready(p_order_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public as $$
declare
  v_uid uuid := auth.uid();
  v_role public.user_role;
  v_ord public.orders%rowtype;
begin
  select role into v_role from public.profiles where id = v_uid and is_active = true;
  select * into v_ord from public.orders where id = p_order_id for update;
  if not found or v_ord.status <> 'preparing' then
    raise exception 'Order must be in preparing status';
  end if;
  if v_role <> 'admin' and not public.is_store_staff(v_ord.store_id) then
    raise exception 'Forbidden: not authorized for this store';
  end if;

  update public.orders set status = 'ready_for_pickup' where id = p_order_id;
  insert into public.order_history (order_id, actor_id, from_status, to_status, note)
  values (p_order_id, v_uid, 'preparing', 'ready_for_pickup', 'Ready for driver pickup');

  return jsonb_build_object('order_id', p_order_id, 'status', 'ready_for_pickup');
end $$;
revoke all on function public.store_mark_ready(uuid) from public, anon;
grant execute on function public.store_mark_ready(uuid) to authenticated;

-- ============== 4. COURIER DISCOVERY (NO CUSTOMER PII) ==============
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
declare
  v_role public.user_role;
begin
  select role into v_role from public.profiles where id = auth.uid() and is_active = true;
  if v_role not in ('courier', 'admin') then
    raise exception 'Forbidden: courier role required';
  end if;

  return query
  select
    o.id, o.order_no, o.store_id, s.name, o.zone_id,
    o.delivery_label, o.distance_km, o.delivery_fee_syp,
    o.payment_method, o.created_at
  from public.orders o
  join public.stores s on s.id = o.store_id
  where o.status = 'ready_for_pickup' and o.assigned_driver_id is null
  order by o.created_at asc;
end $$;
revoke all on function public.get_available_orders_for_courier() from public, anon;
grant execute on function public.get_available_orders_for_courier() to authenticated;

-- ============== 5. CLAIM ORDER (CONCURRENCY LOCK) ==============
create or replace function public.claim_order(p_order_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public as $$
declare
  v_uid uuid := auth.uid();
  v_role public.user_role;
  v_ord public.orders%rowtype;
begin
  select role into v_role from public.profiles where id = v_uid and is_active = true;
  if v_role not in ('courier', 'admin') then
    raise exception 'Forbidden: courier role required';
  end if;

  select * into v_ord from public.orders where id = p_order_id for update;
  if not found then
    raise exception 'Order not found';
  end if;
  if v_ord.status <> 'ready_for_pickup' or v_ord.assigned_driver_id is not null then
    raise exception 'Order is not available for pickup';
  end if;

  insert into public.delivery_assignments (order_id, driver_id, status, assigned_by)
  values (p_order_id, v_uid, 'accepted', v_uid);

  update public.orders
  set assigned_driver_id = v_uid, status = 'on_the_way'
  where id = p_order_id;

  insert into public.order_history (order_id, actor_id, from_status, to_status, note)
  values (p_order_id, v_uid, 'ready_for_pickup', 'on_the_way', 'Claimed by driver');

  return jsonb_build_object('order_id', p_order_id, 'status', 'on_the_way', 'driver_id', v_uid);
end $$;
revoke all on function public.claim_order(uuid) from public, anon;
grant execute on function public.claim_order(uuid) to authenticated;

-- ============== 6. COMPLETE DELIVERY (ATOMIC COD + BALANCES + LEDGER) ==============
create or replace function public.complete_delivery(p_order_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public as $$
declare
  v_uid uuid := auth.uid();
  v_ord public.orders%rowtype;
begin
  select * into v_ord from public.orders where id = p_order_id for update;
  if not found or v_ord.status <> 'on_the_way' or v_ord.assigned_driver_id <> v_uid then
    raise exception 'Forbidden or invalid order state';
  end if;

  update public.orders set status = 'delivered', delivered_at = now() where id = p_order_id;
  update public.delivery_assignments
  set status = 'completed', ended_at = now()
  where order_id = p_order_id and driver_id = v_uid and status = 'accepted';

  if v_ord.payment_method = 'cash_on_delivery' then
    update public.payments
    set status = 'cash_collected', collected_by_driver_id = v_uid, collected_at = now()
    where order_id = p_order_id;

    insert into public.driver_balances (driver_id, wallet_balance_syp, cash_due_syp)
    values (v_uid, 0, v_ord.total_syp)
    on conflict (driver_id) do update
      set cash_due_syp = public.driver_balances.cash_due_syp + excluded.cash_due_syp,
          updated_at = now();

    insert into public.financial_transactions (driver_id, order_id, tx_type, amount_syp, note, created_by)
    values (v_uid, p_order_id, 'cod_collected', v_ord.total_syp, 'COD collected on delivery', v_uid);
  end if;

  insert into public.store_balances (store_id, payable_balance_syp, total_earned_syp, total_commission_syp)
  values (v_ord.store_id, v_ord.store_net_syp, v_ord.store_net_syp, v_ord.commission_syp)
  on conflict (store_id) do update
    set payable_balance_syp = public.store_balances.payable_balance_syp + excluded.payable_balance_syp,
        total_earned_syp = public.store_balances.total_earned_syp + excluded.total_earned_syp,
        total_commission_syp = public.store_balances.total_commission_syp + excluded.total_commission_syp,
        updated_at = now();

  insert into public.financial_transactions (store_id, order_id, tx_type, amount_syp, note, created_by)
  values
    (v_ord.store_id, p_order_id, 'store_order_credit', v_ord.store_net_syp, 'Store net credit for delivered order', v_uid),
    (v_ord.store_id, p_order_id, 'platform_commission', v_ord.commission_syp, 'Platform commission for delivered order', v_uid);

  insert into public.order_history (order_id, actor_id, from_status, to_status, note)
  values (p_order_id, v_uid, 'on_the_way', 'delivered', 'Order delivered');

  return jsonb_build_object('order_id', p_order_id, 'status', 'delivered');
end $$;
revoke all on function public.complete_delivery(uuid) from public, anon;
grant execute on function public.complete_delivery(uuid) to authenticated;

-- ============== 7. CANCEL ORDER ==============
create or replace function public.cancel_order(p_order_id uuid, p_reason text default '')
returns jsonb
language plpgsql
security definer
set search_path = public as $$
declare
  v_uid uuid := auth.uid();
  v_role public.user_role;
  v_ord public.orders%rowtype;
begin
  select role into v_role from public.profiles where id = v_uid and is_active = true;
  select * into v_ord from public.orders where id = p_order_id for update;
  if not found or v_ord.status in ('delivered', 'rejected', 'cancelled') then
    raise exception 'Order cannot be cancelled';
  end if;

  if v_role = 'customer' then
    if v_ord.customer_id <> v_uid or v_ord.status not in ('pending_payment', 'pending_store') then
      raise exception 'Forbidden: customer can only cancel own order before preparing';
    end if;
  elsif v_role <> 'admin' then
    raise exception 'Forbidden';
  end if;

  update public.orders set status = 'cancelled', rejection_reason = p_reason where id = p_order_id;
  update public.delivery_assignments set status = 'released', ended_at = now(), reason = p_reason
  where order_id = p_order_id and status in ('offered', 'accepted');

  insert into public.order_history (order_id, actor_id, from_status, to_status, note)
  values (p_order_id, v_uid, v_ord.status, 'cancelled', coalesce(p_reason, ''));

  return jsonb_build_object('order_id', p_order_id, 'status', 'cancelled');
end $$;
revoke all on function public.cancel_order(uuid, text) from public, anon;
grant execute on function public.cancel_order(uuid, text) to authenticated;

-- ============== 8. IDEMPOTENT FINANCIAL SETTLEMENTS ==============
create or replace function public.settle_driver_cash(
  p_driver_id uuid,
  p_amount_syp bigint,
  p_receipt_ref text,
  p_idempotency_key uuid
)
returns bigint
language plpgsql
security definer
set search_path = public as $$
declare
  v_uid uuid := auth.uid();
  v_role public.user_role;
  v_bal public.driver_balances%rowtype;
begin
  select role into v_role from public.profiles where id = v_uid and is_active = true;
  if v_role not in ('admin', 'accountant') then
    raise exception 'Forbidden';
  end if;
  if p_amount_syp <= 0 or p_idempotency_key is null then
    raise exception 'Invalid settlement arguments';
  end if;

  select * into v_bal from public.driver_balances where driver_id = p_driver_id for update;
  if exists (select 1 from public.financial_transactions where idempotency_key = p_idempotency_key) then
    return coalesce(v_bal.cash_due_syp, 0);
  end if;
  if not found or v_bal.cash_due_syp < p_amount_syp then
    raise exception 'Insufficient cash_due_syp balance';
  end if;

  update public.driver_balances
  set cash_due_syp = cash_due_syp - p_amount_syp, updated_at = now()
  where driver_id = p_driver_id
  returning cash_due_syp into v_bal.cash_due_syp;

  insert into public.financial_transactions (idempotency_key, driver_id, tx_type, amount_syp, receipt_ref, note, created_by)
  values (p_idempotency_key, p_driver_id, 'driver_cash_settlement', -p_amount_syp, p_receipt_ref, 'Driver COD cash settlement', v_uid);

  return v_bal.cash_due_syp;
end $$;
revoke all on function public.settle_driver_cash(uuid, bigint, text, uuid) from public, anon;
grant execute on function public.settle_driver_cash(uuid, bigint, text, uuid) to authenticated;

create or replace function public.topup_driver_balance(
  p_driver_id uuid,
  p_amount_syp bigint,
  p_note text,
  p_idempotency_key uuid
)
returns bigint
language plpgsql
security definer
set search_path = public as $$
declare
  v_uid uuid := auth.uid();
  v_role public.user_role;
  v_allow boolean;
  v_new_bal bigint;
begin
  select role into v_role from public.profiles where id = v_uid and is_active = true;
  if v_role not in ('admin', 'accountant') then
    raise exception 'Forbidden';
  end if;
  if p_amount_syp <= 0 or p_idempotency_key is null then
    raise exception 'Invalid topup arguments';
  end if;

  if exists (select 1 from public.financial_transactions where idempotency_key = p_idempotency_key) then
    select wallet_balance_syp into v_new_bal from public.driver_balances where driver_id = p_driver_id;
    return coalesce(v_new_bal, 0);
  end if;

  select allow_topup into v_allow from public.driver_profiles where user_id = p_driver_id;
  if not coalesce(v_allow, false) then
    raise exception 'Top-up is disabled for this driver';
  end if;

  insert into public.driver_balances (driver_id, wallet_balance_syp, cash_due_syp)
  values (p_driver_id, p_amount_syp, 0)
  on conflict (driver_id) do update
    set wallet_balance_syp = public.driver_balances.wallet_balance_syp + excluded.wallet_balance_syp,
        updated_at = now()
  returning wallet_balance_syp into v_new_bal;

  insert into public.financial_transactions (idempotency_key, driver_id, tx_type, amount_syp, note, created_by)
  values (p_idempotency_key, p_driver_id, 'driver_topup', p_amount_syp, coalesce(p_note, 'Driver top-up'), v_uid);

  return v_new_bal;
end $$;
revoke all on function public.topup_driver_balance(uuid, bigint, text, uuid) from public, anon;
grant execute on function public.topup_driver_balance(uuid, bigint, text, uuid) to authenticated;

create or replace function public.settle_store_balance(
  p_store_id uuid,
  p_amount_syp bigint,
  p_receipt_ref text,
  p_idempotency_key uuid
)
returns bigint
language plpgsql
security definer
set search_path = public as $$
declare
  v_uid uuid := auth.uid();
  v_role public.user_role;
  v_bal public.store_balances%rowtype;
begin
  select role into v_role from public.profiles where id = v_uid and is_active = true;
  if v_role not in ('admin', 'accountant') then
    raise exception 'Forbidden';
  end if;
  if p_amount_syp <= 0 or p_idempotency_key is null then
    raise exception 'Invalid store settlement arguments';
  end if;

  select * into v_bal from public.store_balances where store_id = p_store_id for update;
  if exists (select 1 from public.financial_transactions where idempotency_key = p_idempotency_key) then
    return coalesce(v_bal.payable_balance_syp, 0);
  end if;
  if not found or v_bal.payable_balance_syp < p_amount_syp then
    raise exception 'Insufficient store payable_balance_syp';
  end if;

  update public.store_balances
  set payable_balance_syp = payable_balance_syp - p_amount_syp, updated_at = now()
  where store_id = p_store_id
  returning payable_balance_syp into v_bal.payable_balance_syp;

  insert into public.financial_transactions (idempotency_key, store_id, tx_type, amount_syp, receipt_ref, note, created_by)
  values (p_idempotency_key, p_store_id, 'store_settlement', -p_amount_syp, p_receipt_ref, 'Store balance settlement', v_uid);

  return v_bal.payable_balance_syp;
end $$;
revoke all on function public.settle_store_balance(uuid, bigint, text, uuid) from public, anon;
grant execute on function public.settle_store_balance(uuid, bigint, text, uuid) to authenticated;

-- ============== 9. NOTIFICATIONS ==============
create or replace function public.mark_notification_read(p_notification_id uuid)
returns void
language plpgsql
security definer
set search_path = public as $$
begin
  update public.notifications
  set is_read = true
  where id = p_notification_id and user_id = auth.uid();
end $$;
revoke all on function public.mark_notification_read(uuid) from public, anon;
grant execute on function public.mark_notification_read(uuid) to authenticated;
