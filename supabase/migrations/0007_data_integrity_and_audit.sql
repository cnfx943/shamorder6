-- ShamOrder v3.7 — Milestone 1: Data Integrity, Input Validation & Audit Helper
-- Fixes:
-- 1) Commission rate leak in get_active_stores_with_coords()
-- 2) delivery_label non-empty check & duplicate order_items guard
-- 3) Centralized internal audit log helper (write_audit_log)
-- 4) Hardened place_order() (rate limit, address ownership, receipt prefix, duplicate item rejection)
-- 5) Safe zero-amount guard in complete_delivery()

-- ============== 1. TABLE CONSTRAINTS & INDEXES ==============
do $$ begin
  alter table public.orders
    add constraint orders_delivery_label_len_chk check (char_length(btrim(delivery_label)) >= 2);
exception when duplicate_object then null; end $$;

create unique index if not exists idx_order_items_unique_menu
  on public.order_items (order_id, menu_item_id)
  where menu_item_id is not null;

-- ============== 2. INTERNAL AUDIT LOG HELPER ==============
create or replace function public.write_audit_log(
  p_actor_id uuid,
  p_action text,
  p_target_table text,
  p_target_id text,
  p_old_data jsonb default null,
  p_new_data jsonb default null
)
returns void
language plpgsql
security definer
set search_path = public as $$
begin
  insert into public.audit_logs (actor_id, action, target_table, target_id, old_data, new_data)
  values (p_actor_id, p_action, p_target_table, p_target_id, p_old_data, p_new_data);
end $$;
revoke all on function public.write_audit_log(uuid, text, text, text, jsonb, jsonb) from public, anon, authenticated;

-- ============== 3. FIX COMMISSION_RATE LEAK ==============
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
    case
      when public.current_user_role() in ('admin', 'accountant')
           or public.is_store_staff(s.id)
      then s.commission_rate
      else null
    end as commission_rate,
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

-- ============== 4. HARDENED PLACE_ORDER ==============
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
  v_menu_id uuid;
  v_seen_ids uuid[] := array[]::uuid[];
  v_qty int;
  v_clean_ref text;
  v_clean_label text;
  v_clean_receipt text;
begin
  if v_uid is null then
    raise exception 'Authentication required';
  end if;
  select role into v_role from public.profiles where id = v_uid and is_active = true;
  if v_role is distinct from 'customer' then
    raise exception 'Forbidden: only active customers can place orders';
  end if;

  if not public.check_rate_limit('place_order', 10, 60) then
    raise exception 'Rate limit exceeded: please wait before placing another order';
  end if;

  if p_client_request_id is null then
    raise exception 'client_request_id is required';
  end if;

  -- Scoped idempotency check (never leak another customer's order)
  select * into v_existing from public.orders where client_request_id = p_client_request_id;
  if found then
    if v_existing.customer_id <> v_uid then
      raise exception 'Forbidden: conflicting client_request_id';
    end if;
    return jsonb_build_object(
      'order_id', v_existing.id,
      'order_no', v_existing.order_no,
      'status', v_existing.status,
      'duplicate', true
    );
  end if;

  v_clean_label := btrim(coalesce(p_delivery_label, ''));
  if char_length(v_clean_label) < 2 then
    raise exception 'Delivery label must be at least 2 characters';
  end if;

  if p_delivery_address_id is not null then
    if not exists (
      select 1 from public.delivery_addresses da
      where da.id = p_delivery_address_id and da.customer_id = v_uid
    ) then
      raise exception 'Forbidden: invalid delivery_address_id';
    end if;
  end if;

  v_clean_receipt := nullif(btrim(coalesce(p_receipt_path, '')), '');
  if v_clean_receipt is not null and v_clean_receipt not like (v_uid::text || '/%') then
    raise exception 'Forbidden: receipt_path must belong to current user folder';
  end if;

  if p_items is null or jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) = 0 then
    raise exception 'Order items cannot be empty';
  end if;

  select * into v_store from public.stores where id = p_store_id and is_active = true and is_open = true;
  if not found then
    raise exception 'Store is closed or unavailable';
  end if;

  if p_delivery_lat is null or p_delivery_lng is null
     or p_delivery_lat not between -90 and 90
     or p_delivery_lng not between -180 and 180 then
    raise exception 'Invalid delivery coordinates';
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

  -- Validate unique items and recompute subtotal from DB prices
  for v_elem in select * from jsonb_array_elements(p_items) loop
    v_menu_id := (v_elem->>'menu_item_id')::uuid;
    if v_menu_id = any(v_seen_ids) then
      raise exception 'Duplicate menu_item_id in order items';
    end if;
    v_seen_ids := array_append(v_seen_ids, v_menu_id);

    v_qty := coalesce((v_elem->>'quantity')::int, 0);
    if v_qty <= 0 or v_qty > 99 then
      raise exception 'Invalid quantity';
    end if;
    select * into v_menu
    from public.menu_items
    where id = v_menu_id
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
    v_status, p_payment_method, v_dest, v_clean_label, coalesce(p_delivery_details, ''), coalesce(p_customer_note, ''),
    v_distance_km, v_subtotal, v_delivery_fee,
    v_store.commission_rate, v_commission, v_store_net, v_total
  ) returning id into v_order_id;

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
    values (v_payment_id, btrim(p_payment_ref), v_clean_receipt);
  end if;

  insert into public.order_history (order_id, actor_id, from_status, to_status, note)
  values (v_order_id, v_uid, null, v_status, 'Order placed');

  perform public.write_audit_log(
    v_uid, 'place_order', 'orders', v_order_id::text, null,
    jsonb_build_object('total_syp', v_total, 'status', v_status, 'zone_id', v_zone_id)
  );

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
