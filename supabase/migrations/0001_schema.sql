-- ShamOrder v3.2 — Complete Normalized Production Schema (PostgreSQL 15+ / PostGIS / Supabase)
-- Covers all 24 domain entities with strict FKs, UNIQUE, CHECK, indexes, immutability, and concurrency locks.

create extension if not exists "pgcrypto";
create extension if not exists "postgis";

-- ============== 1. ENUMS ==============
do $$ begin
  create type public.user_role as enum (
    'customer', 'store_owner', 'store_employee', 'courier', 'accountant', 'admin'
  );
exception when duplicate_object then null; end $$;

do $$ begin
  create type public.store_type as enum ('restaurant', 'supermarket');
exception when duplicate_object then null; end $$;

do $$ begin
  create type public.store_employee_role as enum ('manager', 'cashier', 'kitchen');
exception when duplicate_object then null; end $$;

do $$ begin
  create type public.order_status as enum (
    'pending_payment', 'pending_store', 'preparing',
    'ready_for_pickup', 'on_the_way', 'delivered',
    'rejected', 'cancelled'
  );
exception when duplicate_object then null; end $$;

do $$ begin
  create type public.assignment_status as enum (
    'offered', 'accepted', 'declined', 'released', 'completed'
  );
exception when duplicate_object then null; end $$;

do $$ begin
  create type public.payment_method as enum ('sham_cash', 'cash_on_delivery');
exception when duplicate_object then null; end $$;

do $$ begin
  create type public.payment_status as enum (
    'pending_verification', 'verified', 'rejected',
    'cash_pending', 'cash_collected', 'refunded'
  );
exception when duplicate_object then null; end $$;

do $$ begin
  create type public.financial_tx_type as enum (
    'driver_topup', 'cod_collected', 'driver_cash_settlement',
    'store_order_credit', 'platform_commission', 'store_settlement',
    'refund', 'adjustment'
  );
exception when duplicate_object then null; end $$;

do $$ begin
  create type public.notification_type as enum (
    'order_update', 'payment_update', 'assignment_offer', 'financial_alert', 'system'
  );
exception when duplicate_object then null; end $$;

-- ============== 2. SHARED TRIGGER FUNCTIONS ==============
create or replace function public.prevent_row_mutation()
returns trigger language plpgsql as $$
begin
  raise exception '% is append-only; UPDATE and DELETE are forbidden.', tg_table_name;
end $$;

create or replace function public.set_updated_at()
returns trigger language plpgsql as $$
begin
  new.updated_at := now();
  return new;
end $$;

-- ============== 3. USERS, ROLES & DRIVER PROFILES ==============
create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete restrict,
  phone text not null unique,
  full_name text not null check (char_length(btrim(full_name)) >= 2),
  role public.user_role not null default 'customer',
  is_active boolean not null default true,
  anonymized_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint profiles_syrian_phone_chk check (phone ~ '^\+9639[0-9]{8}$')
);

create or replace function public.protect_profile_sensitive_columns()
returns trigger
language plpgsql
security definer
set search_path = public as $$
begin
  if current_user not in ('postgres', 'supabase_admin')
     and coalesce(current_setting('request.jwt.claim.role', true), '') <> 'service_role' then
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
  end if;
  new.updated_at := now();
  return new;
end $$;

drop trigger if exists trg_protect_profile_columns on public.profiles;
create trigger trg_protect_profile_columns
  before update on public.profiles
  for each row execute function public.protect_profile_sensitive_columns();

create table if not exists public.driver_profiles (
  user_id uuid primary key references public.profiles(id) on delete restrict,
  vehicle_type text not null default 'motorcycle',
  vehicle_label text not null default 'مندوب توصيل',
  allow_topup boolean not null default false,
  is_online boolean not null default false,
  max_cash_limit_syp bigint not null default 500000 check (max_cash_limit_syp >= 0),
  last_location geography(point, 4326),
  last_location_at timestamptz,
  updated_at timestamptz not null default now()
);
create index if not exists idx_driver_online on public.driver_profiles (is_online) where is_online = true;
create index if not exists idx_driver_last_loc on public.driver_profiles using gist (last_location);

drop trigger if exists trg_driver_profiles_updated_at on public.driver_profiles;
create trigger trg_driver_profiles_updated_at
  before update on public.driver_profiles
  for each row execute function public.set_updated_at();

-- ============== 4. ZONES & DELIVERY FEE RULES ==============
create table if not exists public.zones (
  id text primary key, -- preserves the 18 Damascus zone IDs
  name_ar text not null unique,
  center geography(point, 4326) not null,
  radius_meters double precision not null check (radius_meters > 0),
  boundary geography(polygon, 4326), -- circular ST_Buffer approximation unless replaced by official GIS polygons
  color_hex text not null default '#FF5A1F' check (color_hex ~ '^#[0-9A-Fa-f]{6}$'),
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists idx_zones_boundary on public.zones using gist (boundary);
create index if not exists idx_zones_center on public.zones using gist (center);

drop trigger if exists trg_zones_updated_at on public.zones;
create trigger trg_zones_updated_at
  before update on public.zones
  for each row execute function public.set_updated_at();

create table if not exists public.delivery_fee_rules (
  id uuid primary key default gen_random_uuid(),
  zone_id text not null references public.zones(id) on delete restrict,
  base_fee_syp bigint not null default 5000 check (base_fee_syp >= 0),
  per_km_fee_syp bigint not null default 2500 check (per_km_fee_syp >= 0),
  min_fee_syp bigint not null default 0 check (min_fee_syp >= 0),
  max_fee_syp bigint check (max_fee_syp is null or max_fee_syp >= min_fee_syp),
  road_factor numeric(4,2) not null default 1.25 check (road_factor >= 1.00),
  effective_from timestamptz not null default now(),
  effective_to timestamptz,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  constraint fee_rule_dates_chk check (effective_to is null or effective_to > effective_from)
);
create unique index if not exists idx_fee_rule_active_zone
  on public.delivery_fee_rules (zone_id)
  where is_active = true and effective_to is null;

-- ============== 5. STORES, EMPLOYEES, CATEGORIES & MENU ==============
create table if not exists public.stores (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid references public.profiles(id) on delete restrict,
  zone_id text not null references public.zones(id) on delete restrict,
  name text not null check (char_length(btrim(name)) >= 2),
  type public.store_type not null default 'restaurant',
  location geography(point, 4326) not null,
  rating numeric(2,1) not null default 5.0 check (rating between 0 and 5),
  prep_minutes int not null default 15 check (prep_minutes between 5 and 180),
  badge text not null default '',
  commission_rate numeric(5,2) not null default 10.00 check (commission_rate between 0 and 100),
  is_open boolean not null default true,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists idx_stores_zone_open on public.stores (zone_id, is_open) where is_active = true;

create or replace function public.protect_store_sensitive_columns()
returns trigger
language plpgsql
security definer
set search_path = public as $$
declare
  v_role text;
begin
  if current_user not in ('postgres', 'supabase_admin')
     and coalesce(current_setting('request.jwt.claim.role', true), '') <> 'service_role' then
    select role::text into v_role from public.profiles where id = auth.uid();
    if coalesce(v_role, '') <> 'admin' then
      if new.commission_rate is distinct from old.commission_rate then
        raise exception 'Forbidden: only admin can change commission_rate';
      end if;
      if new.owner_id is distinct from old.owner_id then
        raise exception 'Forbidden: only admin can change owner_id';
      end if;
      if new.zone_id is distinct from old.zone_id then
        raise exception 'Forbidden: only admin can change zone_id';
      end if;
    end if;
  end if;
  new.updated_at := now();
  return new;
end $$;

drop trigger if exists trg_protect_store_columns on public.stores;
create trigger trg_protect_store_columns
  before update on public.stores
  for each row execute function public.protect_store_sensitive_columns();

create table if not exists public.store_employees (
  id uuid primary key default gen_random_uuid(),
  store_id uuid not null references public.stores(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete restrict,
  employee_role public.store_employee_role not null default 'cashier',
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  unique (store_id, user_id)
);
create index if not exists idx_store_emp_user on public.store_employees (user_id) where is_active = true;

create table if not exists public.product_categories (
  id uuid primary key default gen_random_uuid(),
  store_id uuid not null references public.stores(id) on delete cascade,
  name_ar text not null check (char_length(btrim(name_ar)) >= 1),
  sort_order int not null default 0,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  unique (store_id, name_ar)
);

create table if not exists public.menu_items (
  id uuid primary key default gen_random_uuid(),
  store_id uuid not null references public.stores(id) on delete restrict,
  category_id uuid references public.product_categories(id) on delete set null,
  name text not null check (char_length(btrim(name)) >= 1),
  description text not null default '',
  price_syp bigint not null check (price_syp > 0),
  image_path text,
  is_available boolean not null default true,
  is_archived boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists idx_menu_items_store_avail
  on public.menu_items (store_id, category_id)
  where is_available = true and is_archived = false;

drop trigger if exists trg_menu_items_updated_at on public.menu_items;
create trigger trg_menu_items_updated_at
  before update on public.menu_items
  for each row execute function public.set_updated_at();

-- ============== 6. ADDRESSES & SHOPPING CARTS ==============
create table if not exists public.delivery_addresses (
  id uuid primary key default gen_random_uuid(),
  customer_id uuid not null references public.profiles(id) on delete cascade,
  zone_id text not null references public.zones(id) on delete restrict,
  label text not null check (char_length(btrim(label)) >= 2),
  address_details text not null default '',
  location geography(point, 4326) not null,
  is_default boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists idx_addresses_customer on public.delivery_addresses (customer_id);
create unique index if not exists idx_addresses_single_default
  on public.delivery_addresses (customer_id) where is_default = true;

drop trigger if exists trg_addresses_updated_at on public.delivery_addresses;
create trigger trg_addresses_updated_at
  before update on public.delivery_addresses
  for each row execute function public.set_updated_at();

create table if not exists public.shopping_carts (
  id uuid primary key default gen_random_uuid(),
  customer_id uuid not null unique references public.profiles(id) on delete cascade,
  store_id uuid not null references public.stores(id) on delete restrict,
  customer_note text not null default '',
  updated_at timestamptz not null default now()
);

create table if not exists public.shopping_cart_items (
  id uuid primary key default gen_random_uuid(),
  cart_id uuid not null references public.shopping_carts(id) on delete cascade,
  menu_item_id uuid not null references public.menu_items(id) on delete restrict,
  quantity int not null check (quantity > 0 and quantity <= 99),
  unique (cart_id, menu_item_id)
);

-- ============== 7. ORDERS, SNAPSHOTS & HISTORY ==============
create table if not exists public.orders (
  id uuid primary key default gen_random_uuid(),
  order_no bigserial not null unique,
  client_request_id uuid not null unique,
  customer_id uuid not null references public.profiles(id) on delete restrict,
  store_id uuid not null references public.stores(id) on delete restrict,
  zone_id text not null references public.zones(id) on delete restrict,
  delivery_address_id uuid references public.delivery_addresses(id) on delete set null,
  assigned_driver_id uuid references public.profiles(id) on delete restrict,
  status public.order_status not null default 'pending_store',
  payment_method public.payment_method not null,

  delivery_point geography(point, 4326) not null,
  delivery_label text not null,
  delivery_details text not null default '',
  customer_note text not null default '',

  distance_km numeric(6,2) not null check (distance_km >= 0),
  subtotal_syp bigint not null check (subtotal_syp > 0),
  delivery_fee_syp bigint not null check (delivery_fee_syp >= 0),
  commission_rate_snapshot numeric(5,2) not null check (commission_rate_snapshot between 0 and 100),
  commission_syp bigint not null default 0 check (commission_syp >= 0),
  store_net_syp bigint not null default 0 check (store_net_syp >= 0),
  total_syp bigint not null,

  prep_minutes int check (prep_minutes is null or prep_minutes between 5 and 180),
  rejection_reason text,
  delivered_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint orders_total_chk check (total_syp = subtotal_syp + delivery_fee_syp),
  constraint orders_store_split_chk check (store_net_syp + commission_syp = subtotal_syp)
);
create index if not exists idx_orders_status_created on public.orders (status, created_at desc);
create index if not exists idx_orders_customer on public.orders (customer_id, created_at desc);
create index if not exists idx_orders_store on public.orders (store_id, created_at desc);
create index if not exists idx_orders_driver on public.orders (assigned_driver_id, created_at desc);

drop trigger if exists trg_orders_updated_at on public.orders;
create trigger trg_orders_updated_at
  before update on public.orders
  for each row execute function public.set_updated_at();

create table if not exists public.order_items (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references public.orders(id) on delete restrict,
  menu_item_id uuid references public.menu_items(id) on delete set null,
  name_snapshot text not null,
  description_snapshot text not null default '',
  unit_price_snapshot bigint not null check (unit_price_snapshot > 0),
  quantity int not null check (quantity > 0),
  line_total_snapshot bigint not null,
  constraint order_items_line_total_chk check (line_total_snapshot = unit_price_snapshot * quantity)
);
create index if not exists idx_order_items_order on public.order_items (order_id);

create table if not exists public.order_history (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references public.orders(id) on delete restrict,
  actor_id uuid references public.profiles(id) on delete restrict,
  from_status public.order_status,
  to_status public.order_status not null,
  note text not null default '',
  created_at timestamptz not null default now()
);
create index if not exists idx_order_history_order on public.order_history (order_id, created_at desc);

drop trigger if exists trg_order_history_immutable on public.order_history;
create trigger trg_order_history_immutable
  before update or delete on public.order_history
  for each row execute function public.prevent_row_mutation();

-- ============== 8. DRIVER ASSIGNMENTS & GPS ==============
create table if not exists public.delivery_assignments (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references public.orders(id) on delete restrict,
  driver_id uuid not null references public.profiles(id) on delete restrict,
  status public.assignment_status not null default 'accepted',
  assigned_by uuid references public.profiles(id) on delete restrict,
  reason text not null default '',
  created_at timestamptz not null default now(),
  ended_at timestamptz
);
create unique index if not exists idx_one_active_assignment_per_order
  on public.delivery_assignments (order_id)
  where status in ('offered', 'accepted');
create index if not exists idx_assignments_driver on public.delivery_assignments (driver_id, created_at desc);

create table if not exists public.driver_location_updates (
  id bigserial primary key,
  order_id uuid not null references public.orders(id) on delete cascade,
  driver_id uuid not null references public.profiles(id) on delete restrict,
  point geography(point, 4326) not null,
  accuracy_meters real check (accuracy_meters is null or accuracy_meters >= 0),
  recorded_at timestamptz not null default now()
);
create index if not exists idx_driver_locs_order_time on public.driver_location_updates (order_id, recorded_at desc);
create index if not exists idx_driver_locs_recorded_at on public.driver_location_updates (recorded_at);

-- ============== 9. PAYMENTS & SHAM CASH ==============
create table if not exists public.payments (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null unique references public.orders(id) on delete restrict,
  method public.payment_method not null,
  amount_syp bigint not null check (amount_syp > 0),
  status public.payment_status not null,
  collected_by_driver_id uuid references public.profiles(id) on delete restrict,
  collected_at timestamptz,
  verified_by uuid references public.profiles(id) on delete restrict,
  verified_at timestamptz,
  rejection_reason text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists idx_payments_status on public.payments (status, created_at desc);

drop trigger if exists trg_payments_updated_at on public.payments;
create trigger trg_payments_updated_at
  before update on public.payments
  for each row execute function public.set_updated_at();

create table if not exists public.sham_cash_references (
  id uuid primary key default gen_random_uuid(),
  payment_id uuid not null unique references public.payments(id) on delete restrict,
  transfer_ref text not null check (char_length(btrim(transfer_ref)) >= 4),
  sender_name text not null default '',
  receipt_path text,
  is_verified boolean not null default false,
  verified_by uuid references public.profiles(id) on delete restrict,
  verified_at timestamptz,
  created_at timestamptz not null default now()
);
create unique index if not exists idx_sham_cash_unique_ref
  on public.sham_cash_references (lower(regexp_replace(transfer_ref, '\s+', '', 'g')));

-- ============== 10. BALANCES & IMMUTABLE FINANCIAL LEDGER ==============
create table if not exists public.driver_balances (
  driver_id uuid primary key references public.profiles(id) on delete restrict,
  wallet_balance_syp bigint not null default 0,
  cash_due_syp bigint not null default 0 check (cash_due_syp >= 0),
  updated_at timestamptz not null default now()
);

create table if not exists public.store_balances (
  store_id uuid primary key references public.stores(id) on delete restrict,
  payable_balance_syp bigint not null default 0 check (payable_balance_syp >= 0),
  total_earned_syp bigint not null default 0 check (total_earned_syp >= 0),
  total_commission_syp bigint not null default 0 check (total_commission_syp >= 0),
  updated_at timestamptz not null default now()
);

create table if not exists public.financial_transactions (
  id uuid primary key default gen_random_uuid(),
  idempotency_key uuid unique,
  driver_id uuid references public.profiles(id) on delete restrict,
  store_id uuid references public.stores(id) on delete restrict,
  order_id uuid references public.orders(id) on delete restrict,
  tx_type public.financial_tx_type not null,
  amount_syp bigint not null check (amount_syp <> 0),
  receipt_ref text,
  note text not null default '',
  created_by uuid not null references public.profiles(id) on delete restrict,
  created_at timestamptz not null default now(),
  constraint fin_tx_target_chk check (driver_id is not null or store_id is not null)
);
create index if not exists idx_fin_tx_driver on public.financial_transactions (driver_id, created_at desc);
create index if not exists idx_fin_tx_store on public.financial_transactions (store_id, created_at desc);
create index if not exists idx_fin_tx_order on public.financial_transactions (order_id);

drop trigger if exists trg_fin_tx_immutable on public.financial_transactions;
create trigger trg_fin_tx_immutable
  before update or delete on public.financial_transactions
  for each row execute function public.prevent_row_mutation();

-- ============== 11. NOTIFICATIONS, DEVICE TOKENS, SETTINGS & AUDIT ==============
create table if not exists public.notifications (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  type public.notification_type not null,
  title text not null,
  body text not null,
  data jsonb not null default '{}'::jsonb,
  is_read boolean not null default false,
  created_at timestamptz not null default now()
);
create index if not exists idx_notifications_user_unread
  on public.notifications (user_id, created_at desc) where is_read = false;

create table if not exists public.device_tokens (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  fcm_token text not null unique,
  platform text not null check (platform in ('android', 'ios', 'web')),
  updated_at timestamptz not null default now()
);

create table if not exists public.app_settings (
  key text primary key,
  value jsonb not null,
  updated_by uuid references public.profiles(id) on delete restrict,
  updated_at timestamptz not null default now()
);

create table if not exists public.audit_logs (
  id uuid primary key default gen_random_uuid(),
  actor_id uuid references public.profiles(id) on delete restrict,
  action text not null,
  target_table text not null,
  target_id text not null,
  old_data jsonb,
  new_data jsonb,
  created_at timestamptz not null default now()
);
create index if not exists idx_audit_target on public.audit_logs (target_table, target_id, created_at desc);

drop trigger if exists trg_audit_logs_immutable on public.audit_logs;
create trigger trg_audit_logs_immutable
  before update or delete on public.audit_logs
  for each row execute function public.prevent_row_mutation();
