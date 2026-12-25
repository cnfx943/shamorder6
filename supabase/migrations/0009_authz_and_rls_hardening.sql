-- ShamOrder v3.7 — Milestone 3: Authorization, Null-Role Bypass Fixes & RLS Tightening
-- Fixes critical PL/pgSQL bug where `if v_role not in (...)` evaluated to NULL (falsy) when v_role IS NULL.

-- ============== 1. STRICT ROLE GUARD HELPERS ==============
create or replace function public.require_role(variadic p_allowed public.user_role[])
returns public.user_role
language plpgsql
stable
security definer
set search_path = public as $$
declare
  v_uid uuid := auth.uid();
  v_role public.user_role;
begin
  if v_uid is null then
    raise exception 'Authentication required';
  end if;
  select role into v_role
  from public.profiles
  where id = v_uid and is_active = true;

  if v_role is null or not (v_role = any(p_allowed)) then
    raise exception 'Forbidden: insufficient role';
  end if;
  return v_role;
end $$;
revoke all on function public.require_role(public.user_role[]) from public, anon;
grant execute on function public.require_role(public.user_role[]) to authenticated;

create or replace function public.is_store_manager_or_owner(p_store_id uuid)
returns boolean
language sql
stable
security definer
set search_path = public as $$
  select exists (
    select 1 from public.stores s
    where s.id = p_store_id and s.owner_id = auth.uid()
  ) or exists (
    select 1 from public.store_employees se
    where se.store_id = p_store_id
      and se.user_id = auth.uid()
      and se.is_active = true
      and se.employee_role = 'manager'
  );
$$;
revoke all on function public.is_store_manager_or_owner(uuid) from public, anon;
grant execute on function public.is_store_manager_or_owner(uuid) to authenticated;

-- ============== 2. TIGHTEN NOTIFICATIONS & MENU RLS ==============
drop policy if exists notifications_mark_read_self on public.notifications;
-- Clients read via RLS and mark read strictly via mark_notification_read() RPC.

drop policy if exists categories_write on public.product_categories;
create policy categories_write on public.product_categories
  for all using (
    public.is_store_manager_or_owner(store_id) or public.current_user_role() = 'admin'
  )
  with check (
    public.is_store_manager_or_owner(store_id) or public.current_user_role() = 'admin'
  );

drop policy if exists menu_staff_or_admin_write on public.menu_items;
create policy menu_staff_or_admin_write on public.menu_items
  for all using (
    public.is_store_manager_or_owner(store_id) or public.current_user_role() = 'admin'
  )
  with check (
    public.is_store_manager_or_owner(store_id) or public.current_user_role() = 'admin'
  );

-- Force courier discovery exclusively through get_available_orders_for_courier()
revoke all on public.courier_available_orders from public, anon, authenticated;

-- ============== 3. PATCH ALL SECURITY DEFINER RPCs WITH require_role() ==============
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
  where o.status = 'ready_for_pickup' and o.assigned_driver_id is null
  order by o.created_at asc;
end $$;
revoke all on function public.get_available_orders_for_courier() from public, anon;
grant execute on function public.get_available_orders_for_courier() to authenticated;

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
  v_ord public.orders%rowtype;
  v_pay public.payments%rowtype;
  v_next public.order_status;
begin
  perform public.require_role('accountant', 'admin');

  select * into v_ord from public.orders where id = p_order_id for update;
  if not found or v_ord.status <> 'pending_payment' then
    raise exception 'Order not awaiting payment verification';
  end if;
  select * into v_pay from public.payments where order_id = p_order_id for update;
  if not found or v_pay.status <> 'pending_verification' then
    raise exception 'Payment is not pending verification';
  end if;

  if not p_approved and char_length(btrim(coalesce(p_reason, ''))) < 2 then
    raise exception 'Rejection reason is required';
  end if;

  if p_approved then
    v_next := 'pending_store';
    update public.payments set status = 'verified', verified_by = v_uid, verified_at = now() where id = v_pay.id;
    update public.sham_cash_references set is_verified = true, verified_by = v_uid, verified_at = now() where payment_id = v_pay.id;
    update public.orders set status = v_next where id = p_order_id;
  else
    v_next := 'rejected';
    update public.payments set status = 'rejected', rejection_reason = btrim(p_reason), verified_by = v_uid, verified_at = now() where id = v_pay.id;
    update public.orders set status = v_next, rejection_reason = btrim(p_reason) where id = p_order_id;
  end if;

  insert into public.order_history (order_id, actor_id, from_status, to_status, note)
  values (p_order_id, v_uid, 'pending_payment', v_next, coalesce(btrim(p_reason), ''));

  perform public.write_audit_log(
    v_uid, 'verify_shamcash_payment', 'orders', p_order_id::text,
    jsonb_build_object('status', v_ord.status, 'payment_status', v_pay.status),
    jsonb_build_object('status', v_next, 'approved', p_approved, 'reason', btrim(coalesce(p_reason, '')))
  );

  return jsonb_build_object('order_id', p_order_id, 'status', v_next);
end $$;
revoke all on function public.verify_shamcash_payment(uuid, boolean, text) from public, anon;
grant execute on function public.verify_shamcash_payment(uuid, boolean, text) to authenticated;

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
  v_role := public.require_role('store_owner', 'store_employee', 'admin');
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
    if char_length(btrim(coalesce(p_reason, ''))) < 2 then
      raise exception 'Rejection reason is required';
    end if;
    v_next := 'rejected';
    update public.orders set status = v_next, rejection_reason = btrim(p_reason) where id = p_order_id;
  end if;

  insert into public.order_history (order_id, actor_id, from_status, to_status, note)
  values (p_order_id, v_uid, 'pending_store', v_next, coalesce(btrim(p_reason), ''));

  perform public.write_audit_log(
    v_uid, 'store_respond_order', 'orders', p_order_id::text,
    jsonb_build_object('status', v_ord.status),
    jsonb_build_object('status', v_next, 'accept', p_accept)
  );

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
  v_role := public.require_role('store_owner', 'store_employee', 'admin');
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

  perform public.write_audit_log(
    v_uid, 'store_mark_ready', 'orders', p_order_id::text,
    jsonb_build_object('status', 'preparing'),
    jsonb_build_object('status', 'ready_for_pickup')
  );

  return jsonb_build_object('order_id', p_order_id, 'status', 'ready_for_pickup');
end $$;
revoke all on function public.store_mark_ready(uuid) from public, anon;
grant execute on function public.store_mark_ready(uuid) to authenticated;

create or replace function public.cancel_order(p_order_id uuid, p_reason text default '')
returns jsonb
language plpgsql
security definer
set search_path = public as $$
declare
  v_uid uuid := auth.uid();
  v_role public.user_role;
  v_ord public.orders%rowtype;
  v_pay public.payments%rowtype;
begin
  v_role := public.require_role('customer', 'admin');
  select * into v_ord from public.orders where id = p_order_id for update;
  if not found or v_ord.status in ('delivered', 'rejected', 'cancelled') then
    raise exception 'Order cannot be cancelled';
  end if;

  if v_role = 'customer' then
    if v_ord.customer_id <> v_uid or v_ord.status not in ('pending_payment', 'pending_store') then
      raise exception 'Forbidden: customer can only cancel own order before preparing';
    end if;
  end if;

  update public.orders set status = 'cancelled', rejection_reason = coalesce(btrim(p_reason), '') where id = p_order_id;
  update public.delivery_assignments set status = 'released', ended_at = now(), reason = coalesce(btrim(p_reason), '')
  where order_id = p_order_id and status in ('offered', 'accepted');

  -- Flag verified ShamCash payments as refunded for accountant follow-up
  select * into v_pay from public.payments where order_id = p_order_id for update;
  if found and v_pay.status = 'verified' then
    update public.payments set status = 'refunded', rejection_reason = coalesce(btrim(p_reason), 'Order cancelled')
    where id = v_pay.id;
  end if;

  insert into public.order_history (order_id, actor_id, from_status, to_status, note)
  values (p_order_id, v_uid, v_ord.status, 'cancelled', coalesce(btrim(p_reason), ''));

  perform public.write_audit_log(
    v_uid, 'cancel_order', 'orders', p_order_id::text,
    jsonb_build_object('status', v_ord.status),
    jsonb_build_object('status', 'cancelled', 'reason', coalesce(btrim(p_reason), ''))
  );

  return jsonb_build_object('order_id', p_order_id, 'status', 'cancelled');
end $$;
revoke all on function public.cancel_order(uuid, text) from public, anon;
grant execute on function public.cancel_order(uuid, text) to authenticated;
