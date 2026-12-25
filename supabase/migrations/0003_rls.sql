-- ShamOrder v3.2 — Hardened Row Level Security (RLS) Policies & Safe Views

create or replace function public.current_user_role()
returns public.user_role
language sql
stable
security definer
set search_path = public as $$
  select role from public.profiles where id = auth.uid() and is_active = true;
$$;
revoke all on function public.current_user_role() from public, anon;
grant execute on function public.current_user_role() to authenticated;

create or replace function public.is_store_staff(p_store_id uuid)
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
    where se.store_id = p_store_id and se.user_id = auth.uid() and se.is_active = true
  );
$$;
revoke all on function public.is_store_staff(uuid) from public, anon;
grant execute on function public.is_store_staff(uuid) to authenticated;

-- Enable RLS on ALL tables
alter table public.profiles enable row level security;
alter table public.driver_profiles enable row level security;
alter table public.zones enable row level security;
alter table public.delivery_fee_rules enable row level security;
alter table public.stores enable row level security;
alter table public.store_employees enable row level security;
alter table public.product_categories enable row level security;
alter table public.menu_items enable row level security;
alter table public.delivery_addresses enable row level security;
alter table public.shopping_carts enable row level security;
alter table public.shopping_cart_items enable row level security;
alter table public.orders enable row level security;
alter table public.order_items enable row level security;
alter table public.order_history enable row level security;
alter table public.delivery_assignments enable row level security;
alter table public.driver_location_updates enable row level security;
alter table public.payments enable row level security;
alter table public.sham_cash_references enable row level security;
alter table public.driver_balances enable row level security;
alter table public.store_balances enable row level security;
alter table public.financial_transactions enable row level security;
alter table public.notifications enable row level security;
alter table public.device_tokens enable row level security;
alter table public.app_settings enable row level security;
alter table public.audit_logs enable row level security;

-- profiles (no self-referencing subquery; sensitive cols guarded by trigger)
create policy profiles_select_self_or_admin on public.profiles
  for select using (
    id = auth.uid() or public.current_user_role() in ('admin', 'accountant')
  );
create policy profiles_update_self_name on public.profiles
  for update using (id = auth.uid() and is_active = true)
  with check (id = auth.uid());

-- driver_profiles
create policy driver_profiles_select on public.driver_profiles
  for select using (
    user_id = auth.uid() or public.current_user_role() in ('admin', 'accountant')
  );

-- zones & delivery_fee_rules
create policy zones_read_active on public.zones
  for select using (is_active or public.current_user_role() = 'admin');
create policy zones_admin_all on public.zones
  for all using (public.current_user_role() = 'admin')
  with check (public.current_user_role() = 'admin');

create policy fee_rules_read_active on public.delivery_fee_rules
  for select using (is_active or public.current_user_role() in ('admin', 'accountant'));
create policy fee_rules_admin_all on public.delivery_fee_rules
  for all using (public.current_user_role() = 'admin')
  with check (public.current_user_role() = 'admin');

-- stores, store_employees, product_categories, menu_items
create policy stores_read_active on public.stores
  for select using (
    is_active or public.is_store_staff(id) or public.current_user_role() in ('admin', 'accountant')
  );
create policy stores_admin_all on public.stores
  for all using (public.current_user_role() = 'admin')
  with check (public.current_user_role() = 'admin');
create policy stores_owner_update on public.stores
  for update using (owner_id = auth.uid())
  with check (owner_id = auth.uid());

create policy store_employees_select on public.store_employees
  for select using (
    user_id = auth.uid()
    or public.is_store_staff(store_id)
    or public.current_user_role() = 'admin'
  );
create policy store_employees_owner_or_admin_write on public.store_employees
  for all using (
    public.current_user_role() = 'admin'
    or exists (select 1 from public.stores s where s.id = store_id and s.owner_id = auth.uid())
  )
  with check (
    public.current_user_role() = 'admin'
    or exists (select 1 from public.stores s where s.id = store_id and s.owner_id = auth.uid())
  );

create policy categories_read on public.product_categories
  for select using (
    is_active or public.is_store_staff(store_id) or public.current_user_role() = 'admin'
  );
create policy categories_write on public.product_categories
  for all using (
    public.is_store_staff(store_id) or public.current_user_role() = 'admin'
  )
  with check (
    public.is_store_staff(store_id) or public.current_user_role() = 'admin'
  );

create policy menu_read_public on public.menu_items
  for select using (
    (is_available and not is_archived)
    or public.is_store_staff(store_id)
    or public.current_user_role() = 'admin'
  );
create policy menu_staff_or_admin_write on public.menu_items
  for all using (
    public.is_store_staff(store_id) or public.current_user_role() = 'admin'
  )
  with check (
    public.is_store_staff(store_id) or public.current_user_role() = 'admin'
  );

-- delivery_addresses & shopping_carts
create policy addresses_self on public.delivery_addresses
  for all using (customer_id = auth.uid() or public.current_user_role() = 'admin')
  with check (customer_id = auth.uid() or public.current_user_role() = 'admin');

create policy carts_self on public.shopping_carts
  for all using (customer_id = auth.uid())
  with check (customer_id = auth.uid());

create policy cart_items_self on public.shopping_cart_items
  for all using (
    exists (select 1 from public.shopping_carts c where c.id = cart_id and c.customer_id = auth.uid())
  )
  with check (
    exists (select 1 from public.shopping_carts c where c.id = cart_id and c.customer_id = auth.uid())
  );

-- orders, order_items, order_history (read-only for clients; mutated via RPC)
create policy orders_select_authorized on public.orders
  for select using (
    customer_id = auth.uid()
    or assigned_driver_id = auth.uid()
    or public.is_store_staff(store_id)
    or public.current_user_role() in ('admin', 'accountant')
  );

drop view if exists public.courier_available_orders;
create view public.courier_available_orders
with (security_invoker = true) as
select
  o.id,
  o.order_no,
  o.store_id,
  s.name as store_name,
  o.zone_id,
  o.delivery_label,
  o.distance_km,
  o.delivery_fee_syp,
  o.payment_method,
  o.created_at
from public.orders o
join public.stores s on s.id = o.store_id
where o.status = 'ready_for_pickup' and o.assigned_driver_id is null;
revoke all on public.courier_available_orders from public, anon;

create policy order_items_select on public.order_items
  for select using (
    exists (
      select 1 from public.orders o
      where o.id = order_id and (
        o.customer_id = auth.uid()
        or o.assigned_driver_id = auth.uid()
        or public.is_store_staff(o.store_id)
        or public.current_user_role() in ('admin', 'accountant')
      )
    )
  );

create policy order_history_select on public.order_history
  for select using (
    exists (
      select 1 from public.orders o
      where o.id = order_id and (
        o.customer_id = auth.uid()
        or o.assigned_driver_id = auth.uid()
        or public.is_store_staff(o.store_id)
        or public.current_user_role() in ('admin', 'accountant')
      )
    )
  );

-- delivery_assignments & driver_location_updates
create policy assignments_select on public.delivery_assignments
  for select using (
    driver_id = auth.uid()
    or public.current_user_role() in ('admin', 'accountant')
    or exists (select 1 from public.orders o where o.id = order_id and public.is_store_staff(o.store_id))
  );

create policy driver_locs_select on public.driver_location_updates
  for select using (
    driver_id = auth.uid()
    or public.current_user_role() = 'admin'
    or exists (
      select 1 from public.orders o
      where o.id = order_id and o.customer_id = auth.uid() and o.status = 'on_the_way'
    )
  );
create policy driver_locs_insert on public.driver_location_updates
  for insert with check (
    driver_id = auth.uid()
    and exists (
      select 1 from public.orders o
      where o.id = order_id and o.assigned_driver_id = auth.uid() and o.status = 'on_the_way'
    )
  );

-- payments & sham_cash_references
create policy payments_select on public.payments
  for select using (
    public.current_user_role() in ('admin', 'accountant')
    or exists (
      select 1 from public.orders o
      where o.id = order_id and (o.customer_id = auth.uid() or o.assigned_driver_id = auth.uid())
    )
  );

create policy sham_cash_select on public.sham_cash_references
  for select using (
    public.current_user_role() in ('admin', 'accountant')
    or exists (
      select 1 from public.payments p
      join public.orders o on o.id = p.order_id
      where p.id = payment_id and o.customer_id = auth.uid()
    )
  );

-- driver_balances, store_balances, financial_transactions (read-only; RPC writes)
create policy driver_balances_select on public.driver_balances
  for select using (
    driver_id = auth.uid() or public.current_user_role() in ('admin', 'accountant')
  );

create policy store_balances_select on public.store_balances
  for select using (
    public.is_store_staff(store_id) or public.current_user_role() in ('admin', 'accountant')
  );

create policy fin_tx_select on public.financial_transactions
  for select using (
    driver_id = auth.uid()
    or (store_id is not null and public.is_store_staff(store_id))
    or public.current_user_role() in ('admin', 'accountant')
  );

-- notifications, device_tokens, app_settings, audit_logs
create policy notifications_self on public.notifications
  for all using (user_id = auth.uid())
  with check (user_id = auth.uid());

create policy device_tokens_self on public.device_tokens
  for all using (user_id = auth.uid())
  with check (user_id = auth.uid());

create policy app_settings_read on public.app_settings
  for select using (key = 'sham_cash' or public.current_user_role() = 'admin');
create policy app_settings_admin_write on public.app_settings
  for all using (public.current_user_role() = 'admin')
  with check (public.current_user_role() = 'admin');

create policy audit_logs_read_admin on public.audit_logs
  for select using (public.current_user_role() in ('admin', 'accountant'));
