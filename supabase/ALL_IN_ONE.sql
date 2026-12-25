-- ShamOrder: ALL migrations 0001-0020 in one file (fallback for the Supabase SQL Editor on a FRESH project)

-- >>>>>>>>>> supabase/migrations/0001_schema.sql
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

-- >>>>>>>>>> supabase/migrations/0002_seed_18_zones.sql
-- ShamOrder v3.2 — Seed all 18 Damascus & Rif Dimashq zones + default delivery_fee_rules
-- Exact coordinates preserved from lib/data/damascus_data.dart
--
-- IMPORTANT LIMITATION:
-- The `boundary` column uses circular ST_Buffer approximations around each zone
-- center. These circles are NOT exact official administrative boundaries of
-- Damascus / Rif Dimashq neighborhoods and should be replaced with verified
-- GeoJSON polygons before full commercial rollout.

insert into public.zones (id, name_ar, center, radius_meters, boundary, color_hex)
values
  ('damascus', 'مركز دمشق', ST_SetSRID(ST_MakePoint(36.2920, 33.5130), 4326)::geography, 1800, ST_Buffer(ST_SetSRID(ST_MakePoint(36.2920, 33.5130), 4326)::geography, 1800), '#FF5A1F'),
  ('mezzeh', 'المزة', ST_SetSRID(ST_MakePoint(36.2550, 33.5018), 4326)::geography, 1600, ST_Buffer(ST_SetSRID(ST_MakePoint(36.2550, 33.5018), 4326)::geography, 1600), '#F97316'),
  ('dummar', 'ضاحية دمر', ST_SetSRID(ST_MakePoint(36.2436, 33.53148), 4326)::geography, 1500, ST_Buffer(ST_SetSRID(ST_MakePoint(36.2436, 33.53148), 4326)::geography, 1500), '#EA580C'),
  ('jaramana', 'جرمانا', ST_SetSRID(ST_MakePoint(36.3500, 33.4833), 4326)::geography, 1700, ST_Buffer(ST_SetSRID(ST_MakePoint(36.3500, 33.4833), 4326)::geography, 1700), '#EF4444'),
  ('sahnaya', 'صحنايا', ST_SetSRID(ST_MakePoint(36.2224, 33.42937), 4326)::geography, 1800, ST_Buffer(ST_SetSRID(ST_MakePoint(36.2224, 33.42937), 4326)::geography, 1800), '#DB2777'),
  ('qudsaya', 'قدسيا', ST_SetSRID(ST_MakePoint(36.2167, 33.5333), 4326)::geography, 1500, ST_Buffer(ST_SetSRID(ST_MakePoint(36.2167, 33.5333), 4326)::geography, 1500), '#8B5CF6'),
  ('douma', 'دوما', ST_SetSRID(ST_MakePoint(36.4027, 33.57175), 4326)::geography, 2000, ST_Buffer(ST_SetSRID(ST_MakePoint(36.4027, 33.57175), 4326)::geography, 2000), '#0EA5E9'),
  ('altall', 'التل', ST_SetSRID(ST_MakePoint(36.3107, 33.6103), 4326)::geography, 1800, ST_Buffer(ST_SetSRID(ST_MakePoint(36.3107, 33.6103), 4326)::geography, 1800), '#10B981'),
  ('darayya', 'داريا', ST_SetSRID(ST_MakePoint(36.2500, 33.4667), 4326)::geography, 1700, ST_Buffer(ST_SetSRID(ST_MakePoint(36.2500, 33.4667), 4326)::geography, 1700), '#F59E0B'),
  ('szaynab', 'السيدة زينب', ST_SetSRID(ST_MakePoint(36.3363, 33.4465), 4326)::geography, 1800, ST_Buffer(ST_SetSRID(ST_MakePoint(36.3363, 33.4465), 4326)::geography, 1800), '#06B6D4'),
  ('kiswah', 'الكسوة', ST_SetSRID(ST_MakePoint(36.2522, 33.3584), 4326)::geography, 2000, ST_Buffer(ST_SetSRID(ST_MakePoint(36.2522, 33.3584), 4326)::geography, 2000), '#14B8A6'),
  ('qatana', 'قطنا', ST_SetSRID(ST_MakePoint(36.0667, 33.4333), 4326)::geography, 2200, ST_Buffer(ST_SetSRID(ST_MakePoint(36.0667, 33.4333), 4326)::geography, 2200), '#6366F1'),
  ('zabadani', 'الزبداني', ST_SetSRID(ST_MakePoint(36.1042, 33.7258), 4326)::geography, 2400, ST_Buffer(ST_SetSRID(ST_MakePoint(36.1042, 33.7258), 4326)::geography, 2400), '#0284C7'),
  ('qutayfah', 'القطيفة', ST_SetSRID(ST_MakePoint(36.5959, 33.7394), 4326)::geography, 2500, ST_Buffer(ST_SetSRID(ST_MakePoint(36.5959, 33.7394), 4326)::geography, 2500), '#A855F7'),
  ('dumayr', 'الضمير', ST_SetSRID(ST_MakePoint(36.7000, 33.6500), 4326)::geography, 2500, ST_Buffer(ST_SetSRID(ST_MakePoint(36.7000, 33.6500), 4326)::geography, 2500), '#EC4899'),
  ('jayrud', 'جيرود', ST_SetSRID(ST_MakePoint(36.7333, 33.8167), 4326)::geography, 2500, ST_Buffer(ST_SetSRID(ST_MakePoint(36.7333, 33.8167), 4326)::geography, 2500), '#84CC16'),
  ('nabk', 'النبك', ST_SetSRID(ST_MakePoint(36.7333, 34.0333), 4326)::geography, 2600, ST_Buffer(ST_SetSRID(ST_MakePoint(36.7333, 34.0333), 4326)::geography, 2600), '#E11D48'),
  ('yabroud', 'يبرود', ST_SetSRID(ST_MakePoint(36.6667, 33.9667), 4326)::geography, 2500, ST_Buffer(ST_SetSRID(ST_MakePoint(36.6667, 33.9667), 4326)::geography, 2500), '#0D9488')
on conflict (id) do nothing;

-- Default active delivery fee rule per zone
insert into public.delivery_fee_rules (zone_id, base_fee_syp, per_km_fee_syp, min_fee_syp, road_factor)
select id, 5000, 2500, 5000, 1.25
from public.zones
on conflict do nothing;

insert into public.app_settings (key, value)
values (
  'sham_cash',
  jsonb_build_object(
    'holder_name', 'CONFIGURE_IN_ADMIN_PANEL',
    'account_code', 'CONFIGURE_IN_ADMIN_PANEL'
  )
)
on conflict (key) do nothing;

-- >>>>>>>>>> supabase/migrations/0003_rls.sql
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

-- >>>>>>>>>> supabase/migrations/0004_rpc.sql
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

-- >>>>>>>>>> supabase/migrations/0005_storage_and_security.sql
-- ShamOrder v3.3 — Private Storage Policies (ShamCash Receipts), Server-Side Rate Limiting & Retention

-- ============== 1. PRIVATE STORAGE BUCKET FOR SHAMCASH RECEIPTS ==============
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values (
  'shamcash-receipts',
  'shamcash-receipts',
  false,
  5242880, -- 5 MB max
  array['image/jpeg', 'image/png', 'image/webp', 'application/pdf']
)
on conflict (id) do update
set public = false,
    file_size_limit = 5242880,
    allowed_mime_types = array['image/jpeg', 'image/png', 'image/webp', 'application/pdf'];

-- Customer may upload ONLY inside their own folder: <auth.uid()>/<filename>
drop policy if exists shamcash_receipts_upload_own on storage.objects;
create policy shamcash_receipts_upload_own on storage.objects
  for insert to authenticated
  with check (
    bucket_id = 'shamcash-receipts'
    and (storage.foldername(name))[1] = auth.uid()::text
  );

-- Customer may read own receipts; admin & accountant may read all receipts
drop policy if exists shamcash_receipts_read_authorized on storage.objects;
create policy shamcash_receipts_read_authorized on storage.objects
  for select to authenticated
  using (
    bucket_id = 'shamcash-receipts'
    and (
      (storage.foldername(name))[1] = auth.uid()::text
      or public.current_user_role() in ('admin', 'accountant')
    )
  );

-- No client UPDATE or DELETE allowed on receipts (evidence preservation)

-- ============== 2. SERVER-SIDE RATE LIMITING ==============
create table if not exists public.api_rate_limits (
  user_id uuid not null references public.profiles(id) on delete cascade,
  action text not null,
  window_start timestamptz not null,
  hit_count int not null default 1 check (hit_count > 0),
  primary key (user_id, action, window_start)
);
alter table public.api_rate_limits enable row level security;
-- No direct client access; managed strictly via check_rate_limit()

create or replace function public.check_rate_limit(
  p_action text,
  p_max_hits int,
  p_window_seconds int
)
returns boolean
language plpgsql
security definer
set search_path = public as $$
declare
  v_uid uuid := auth.uid();
  v_bucket timestamptz;
  v_count int;
begin
  if v_uid is null then
    return false;
  end if;
  if p_max_hits <= 0 or p_window_seconds <= 0 then
    raise exception 'Invalid rate limit configuration';
  end if;

  v_bucket := to_timestamp(
    floor(extract(epoch from now()) / p_window_seconds) * p_window_seconds
  );

  insert into public.api_rate_limits (user_id, action, window_start, hit_count)
  values (v_uid, p_action, v_bucket, 1)
  on conflict (user_id, action, window_start) do update
    set hit_count = public.api_rate_limits.hit_count + 1
  returning hit_count into v_count;

  return v_count <= p_max_hits;
end $$;
revoke all on function public.check_rate_limit(text, int, int) from public, anon;
grant execute on function public.check_rate_limit(text, int, int) to authenticated;

-- ============== 3. RETENTION CLEANUP HELPER (30-day GPS pruning) ==============
create or replace function public.prune_old_security_data()
returns void
language plpgsql
security definer
set search_path = public as $$
begin
  -- Remove GPS breadcrumbs older than 30 days for terminal orders
  delete from public.driver_location_updates d
  using public.orders o
  where d.order_id = o.id
    and o.status in ('delivered', 'rejected', 'cancelled')
    and d.recorded_at < now() - interval '30 days';

  -- Remove expired rate-limit buckets older than 2 days
  delete from public.api_rate_limits
  where window_start < now() - interval '2 days';
end $$;
revoke all on function public.prune_old_security_data() from public, anon, authenticated;
grant execute on function public.prune_old_security_data() to service_role;

-- Optional: schedule daily cleanup when pg_cron is enabled on Supabase:
-- select cron.schedule('shamorder-daily-prune', '0 3 * * *', $$select public.prune_old_security_data();$$);

-- >>>>>>>>>> supabase/migrations/0006_auth_profile_trigger.sql
-- ShamOrder v3.4 — Fix discovered DB/RLS gaps:
-- 1) Automatically create a `customer` row in public.profiles when a new auth.users record is created via OTP/Auth.
-- 2) Tighten `notifications` RLS so clients CANNOT insert fake notifications for themselves (SELECT + UPDATE is_read only).

create or replace function public.handle_new_auth_user()
returns trigger
language plpgsql
security definer
set search_path = public as $$
declare
  v_phone text;
  v_name text;
begin
  v_phone := coalesce(new.phone, '');
  v_name := coalesce(nullif(btrim(new.raw_user_meta_data->>'full_name'), ''), 'مستخدم شام أوردر');

  -- Only insert if phone matches Syrian E.164 format or skip until admin/server populates it
  if v_phone ~ '^\+9639[0-9]{8}$' then
    insert into public.profiles (id, phone, full_name, role, is_active)
    values (new.id, v_phone, v_name, 'customer', true)
    on conflict (id) do nothing;
  end if;
  return new;
end $$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function public.handle_new_auth_user();

-- Tighten notifications RLS: remove broad `for all` policy that allowed client self-INSERT
drop policy if exists notifications_self on public.notifications;
create policy notifications_select_self on public.notifications
  for select using (user_id = auth.uid());
create policy notifications_mark_read_self on public.notifications
  for update using (user_id = auth.uid())
  with check (user_id = auth.uid());

-- >>>>>>>>>> supabase/migrations/0007_data_integrity_and_audit.sql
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

-- >>>>>>>>>> supabase/migrations/0008_auth_profile_hardening.sql
-- ShamOrder v3.7 — Milestone 2: Authentication & Profile Lifecycle Hardening
-- Fixes:
-- 1) Allow email-authenticated non-customer staff/admin accounts without failing Syrian phone regex
-- 2) Always force public OTP sign-ups to role = 'customer'
-- 3) Add server-side OTP request throttling table

-- Conditional phone check: customers MUST have valid Syrian E.164 phone; non-customer staff may be email-only
alter table public.profiles drop constraint if exists profiles_syrian_phone_chk;
alter table public.profiles alter column phone drop not null;

alter table public.profiles
  add constraint profiles_syrian_phone_chk check (
    (role = 'customer' and phone is not null and phone ~ '^\+9639[0-9]{8}$')
    or
    (role <> 'customer' and (phone is null or phone ~ '^\+9639[0-9]{8}$'))
  );

create or replace function public.handle_new_auth_user()
returns trigger
language plpgsql
security definer
set search_path = public as $$
declare
  v_phone text;
  v_name text;
begin
  v_phone := nullif(btrim(coalesce(new.phone, '')), '');
  v_name := coalesce(nullif(btrim(new.raw_user_meta_data->>'full_name'), ''), 'مستخدم شام أوردر');

  -- Public OTP sign-ups strictly create a customer profile
  if v_phone is not null and v_phone ~ '^\+9639[0-9]{8}$' then
    insert into public.profiles (id, phone, full_name, role, is_active)
    values (new.id, v_phone, v_name, 'customer', true)
    on conflict (id) do nothing;
  end if;
  -- Note: Email-based staff/admin accounts are provisioned explicitly via service_role/admin RPC
  -- so uninvited public email sign-ups never obtain elevated privileges.
  return new;
end $$;

create table if not exists public.otp_request_logs (
  id bigserial primary key,
  phone text not null check (phone ~ '^\+9639[0-9]{8}$'),
  ip_hash text not null default '',
  requested_at timestamptz not null default now()
);
create index if not exists idx_otp_logs_phone_time on public.otp_request_logs (phone, requested_at desc);
create index if not exists idx_otp_logs_ip_time on public.otp_request_logs (ip_hash, requested_at desc);
alter table public.otp_request_logs enable row level security;
-- No client access; strictly managed by auth_send_otp Edge Function (service_role)

-- >>>>>>>>>> supabase/migrations/0009_authz_and_rls_hardening.sql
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

-- >>>>>>>>>> supabase/migrations/0010_realtime_publications.sql
-- ShamOrder v3.7 — Milestone 4: Real-Time Order Synchronization Publications
-- Adds order, history, payment, notification, and live tracking tables to supabase_realtime safely.

do $$
declare
  v_table text;
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    foreach v_table in array array[
      'orders',
      'order_history',
      'payments',
      'notifications',
      'driver_location_updates'
    ] loop
      if not exists (
        select 1
        from pg_publication_tables
        where pubname = 'supabase_realtime'
          and schemaname = 'public'
          and tablename = v_table
      ) then
        execute format('alter publication supabase_realtime add table public.%I', v_table);
      end if;
    end loop;
  end if;
end $$;

-- >>>>>>>>>> supabase/migrations/0011_order_state_machine.sql
-- ShamOrder v3.7 — Milestone 5: Database-Level Order State Machine Enforcement

create or replace function public.is_valid_order_transition(
  p_from public.order_status,
  p_to public.order_status
)
returns boolean
language sql
immutable as $$
  select case p_from
    when 'pending_payment' then p_to in ('pending_store', 'rejected', 'cancelled')
    when 'pending_store'   then p_to in ('preparing', 'rejected', 'cancelled')
    when 'preparing'       then p_to in ('ready_for_pickup', 'cancelled')
    when 'ready_for_pickup' then p_to in ('on_the_way', 'cancelled')
    when 'on_the_way'      then p_to in ('delivered', 'ready_for_pickup', 'cancelled')
    else false
  end;
$$;

create or replace function public.enforce_order_state_machine()
returns trigger
language plpgsql as $$
begin
  if new.status is distinct from old.status then
    if not public.is_valid_order_transition(old.status, new.status) then
      raise exception 'Invalid order status transition from % to %', old.status, new.status;
    end if;
  end if;
  return new;
end $$;

drop trigger if exists trg_enforce_order_state_machine on public.orders;
create trigger trg_enforce_order_state_machine
  before update of status on public.orders
  for each row execute function public.enforce_order_state_machine();

-- >>>>>>>>>> supabase/migrations/0012_driver_assignment.sql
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

-- >>>>>>>>>> supabase/migrations/0013_financial_reconciliation.sql
-- ShamOrder v3.7 — Milestone 7: Financial Correctness, Zero-Amount Guard & Reconciliation

create unique index if not exists idx_fin_tx_unique_receipt_ref
  on public.financial_transactions (lower(regexp_replace(receipt_ref, '\s+', '', 'g')))
  where receipt_ref is not null and btrim(receipt_ref) <> '';

-- Zero-amount safe complete_delivery with require_role & audit_logs
create or replace function public.complete_delivery(p_order_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public as $$
declare
  v_uid uuid := auth.uid();
  v_ord public.orders%rowtype;
begin
  perform public.require_role('courier', 'admin');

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

    if v_ord.total_syp > 0 then
      insert into public.financial_transactions (driver_id, order_id, tx_type, amount_syp, note, created_by)
      values (v_uid, p_order_id, 'cod_collected', v_ord.total_syp, 'COD collected on delivery', v_uid);
    end if;
  end if;

  insert into public.store_balances (store_id, payable_balance_syp, total_earned_syp, total_commission_syp)
  values (v_ord.store_id, v_ord.store_net_syp, v_ord.store_net_syp, v_ord.commission_syp)
  on conflict (store_id) do update
    set payable_balance_syp = public.store_balances.payable_balance_syp + excluded.payable_balance_syp,
        total_earned_syp = public.store_balances.total_earned_syp + excluded.total_earned_syp,
        total_commission_syp = public.store_balances.total_commission_syp + excluded.total_commission_syp,
        updated_at = now();

  if v_ord.store_net_syp > 0 then
    insert into public.financial_transactions (store_id, order_id, tx_type, amount_syp, note, created_by)
    values (v_ord.store_id, p_order_id, 'store_order_credit', v_ord.store_net_syp, 'Store net credit for delivered order', v_uid);
  end if;
  if v_ord.commission_syp > 0 then
    insert into public.financial_transactions (store_id, order_id, tx_type, amount_syp, note, created_by)
    values (v_ord.store_id, p_order_id, 'platform_commission', v_ord.commission_syp, 'Platform commission for delivered order', v_uid);
  end if;

  insert into public.order_history (order_id, actor_id, from_status, to_status, note)
  values (p_order_id, v_uid, 'on_the_way', 'delivered', 'Order delivered');

  perform public.write_audit_log(
    v_uid, 'complete_delivery', 'orders', p_order_id::text,
    jsonb_build_object('status', 'on_the_way'),
    jsonb_build_object('status', 'delivered', 'store_net_syp', v_ord.store_net_syp, 'commission_syp', v_ord.commission_syp)
  );

  return jsonb_build_object('order_id', p_order_id, 'status', 'delivered');
end $$;
revoke all on function public.complete_delivery(uuid) from public, anon;
grant execute on function public.complete_delivery(uuid) to authenticated;

-- Hardened settlement RPCs with require_role, receipt checks & audit logs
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
  v_bal public.driver_balances%rowtype;
  v_clean_ref text := btrim(coalesce(p_receipt_ref, ''));
begin
  perform public.require_role('admin', 'accountant');
  if p_amount_syp <= 0 or p_idempotency_key is null or char_length(v_clean_ref) < 2 then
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
  values (p_idempotency_key, p_driver_id, 'driver_cash_settlement', -p_amount_syp, v_clean_ref, 'Driver COD cash settlement', v_uid);

  perform public.write_audit_log(
    v_uid, 'settle_driver_cash', 'driver_balances', p_driver_id::text, null,
    jsonb_build_object('amount_syp', p_amount_syp, 'receipt_ref', v_clean_ref, 'new_cash_due_syp', v_bal.cash_due_syp)
  );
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
  v_allow boolean;
  v_new_bal bigint;
begin
  perform public.require_role('admin', 'accountant');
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
  values (p_idempotency_key, p_driver_id, 'driver_topup', p_amount_syp, coalesce(btrim(p_note), 'Driver top-up'), v_uid);

  perform public.write_audit_log(
    v_uid, 'topup_driver_balance', 'driver_balances', p_driver_id::text, null,
    jsonb_build_object('amount_syp', p_amount_syp, 'new_wallet_balance_syp', v_new_bal)
  );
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
  v_bal public.store_balances%rowtype;
  v_clean_ref text := btrim(coalesce(p_receipt_ref, ''));
begin
  perform public.require_role('admin', 'accountant');
  if p_amount_syp <= 0 or p_idempotency_key is null or char_length(v_clean_ref) < 2 then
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
  values (p_idempotency_key, p_store_id, 'store_settlement', -p_amount_syp, v_clean_ref, 'Store balance settlement', v_uid);

  perform public.write_audit_log(
    v_uid, 'settle_store_balance', 'store_balances', p_store_id::text, null,
    jsonb_build_object('amount_syp', p_amount_syp, 'receipt_ref', v_clean_ref, 'new_payable_balance_syp', v_bal.payable_balance_syp)
  );
  return v_bal.payable_balance_syp;
end $$;
revoke all on function public.settle_store_balance(uuid, bigint, text, uuid) from public, anon;
grant execute on function public.settle_store_balance(uuid, bigint, text, uuid) to authenticated;

-- Reconciliation RPCs (admin/accountant only)
create or replace function public.reconcile_driver_balances()
returns table (
  driver_id uuid,
  cash_due_table bigint,
  cash_due_ledger bigint,
  cash_drift bigint,
  wallet_table bigint,
  wallet_ledger bigint,
  wallet_drift bigint
)
language plpgsql
stable
security definer
set search_path = public as $$
begin
  perform public.require_role('admin', 'accountant');
  return query
  select
    db.driver_id,
    db.cash_due_syp,
    coalesce(sum(ft.amount_syp) filter (where ft.tx_type in ('cod_collected', 'driver_cash_settlement')), 0)::bigint,
    (db.cash_due_syp - coalesce(sum(ft.amount_syp) filter (where ft.tx_type in ('cod_collected', 'driver_cash_settlement')), 0))::bigint,
    db.wallet_balance_syp,
    coalesce(sum(ft.amount_syp) filter (where ft.tx_type in ('driver_topup', 'adjustment')), 0)::bigint,
    (db.wallet_balance_syp - coalesce(sum(ft.amount_syp) filter (where ft.tx_type in ('driver_topup', 'adjustment')), 0))::bigint
  from public.driver_balances db
  left join public.financial_transactions ft on ft.driver_id = db.driver_id
  group by db.driver_id, db.cash_due_syp, db.wallet_balance_syp;
end $$;
revoke all on function public.reconcile_driver_balances() from public, anon;
grant execute on function public.reconcile_driver_balances() to authenticated;

create or replace function public.reconcile_store_balances()
returns table (
  store_id uuid,
  payable_table bigint,
  payable_ledger bigint,
  payable_drift bigint
)
language plpgsql
stable
security definer
set search_path = public as $$
begin
  perform public.require_role('admin', 'accountant');
  return query
  select
    sb.store_id,
    sb.payable_balance_syp,
    coalesce(sum(ft.amount_syp) filter (where ft.tx_type in ('store_order_credit', 'store_settlement')), 0)::bigint,
    (sb.payable_balance_syp - coalesce(sum(ft.amount_syp) filter (where ft.tx_type in ('store_order_credit', 'store_settlement')), 0))::bigint
  from public.store_balances sb
  left join public.financial_transactions ft on ft.store_id = sb.store_id
  group by sb.store_id, sb.payable_balance_syp;
end $$;
revoke all on function public.reconcile_store_balances() from public, anon;
grant execute on function public.reconcile_store_balances() to authenticated;

-- >>>>>>>>>> supabase/migrations/0014_location_tracking.sql
-- ShamOrder v3.7 — Milestone 8: Live Location Tracking RPCs (bounded, rate-limited, privacy-safe)

create or replace function public.record_driver_location(
  p_order_id uuid,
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
  v_ord public.orders%rowtype;
  v_point geography(point, 4326);
begin
  perform public.require_role('courier', 'admin');

  if not public.check_rate_limit('driver_location', 20, 60) then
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

  select * into v_ord from public.orders where id = p_order_id;
  if not found or v_ord.status <> 'on_the_way' or v_ord.assigned_driver_id <> v_uid then
    raise exception 'Forbidden or order is not actively in transit';
  end if;

  v_point := ST_SetSRID(ST_MakePoint(p_lng, p_lat), 4326)::geography;

  insert into public.driver_location_updates (order_id, driver_id, point, accuracy_meters)
  values (p_order_id, v_uid, v_point, p_accuracy);

  update public.driver_profiles
  set last_location = v_point, last_location_at = now(), updated_at = now()
  where user_id = v_uid;

  return jsonb_build_object('recorded', true, 'order_id', p_order_id);
end $$;
revoke all on function public.record_driver_location(uuid, double precision, double precision, real) from public, anon;
grant execute on function public.record_driver_location(uuid, double precision, double precision, real) to authenticated;

create or replace function public.get_order_latest_location(p_order_id uuid)
returns table (
  lat double precision,
  lng double precision,
  accuracy_meters real,
  recorded_at timestamptz
)
language plpgsql
stable
security definer
set search_path = public as $$
declare
  v_uid uuid := auth.uid();
  v_role public.user_role;
  v_ord public.orders%rowtype;
begin
  if v_uid is null then
    raise exception 'Authentication required';
  end if;
  v_role := public.current_user_role();
  select * into v_ord from public.orders where id = p_order_id;
  if not found then
    return;
  end if;

  if not (
    v_role = 'admin'
    or v_ord.assigned_driver_id = v_uid
    or (v_ord.customer_id = v_uid and v_ord.status = 'on_the_way')
  ) then
    raise exception 'Forbidden: location access denied';
  end if;

  return query
  select
    ST_Y(d.point::geometry) as lat,
    ST_X(d.point::geometry) as lng,
    d.accuracy_meters,
    d.recorded_at
  from public.driver_location_updates d
  where d.order_id = p_order_id
  order by d.recorded_at desc
  limit 1;
end $$;
revoke all on function public.get_order_latest_location(uuid) from public, anon;
grant execute on function public.get_order_latest_location(uuid) to authenticated;

-- >>>>>>>>>> supabase/migrations/0015_notification_triggers.sql
-- ShamOrder v3.7 — Milestone 9: Notification Triggers & Device Token Lifecycle

create or replace function public.notify_on_order_history()
returns trigger
language plpgsql
security definer
set search_path = public as $$
declare
  v_ord public.orders%rowtype;
  v_title text;
  v_body text;
  v_store_owner uuid;
begin
  select * into v_ord from public.orders where id = new.order_id;
  if not found then
    return new;
  end if;

  -- Notify customer on key lifecycle updates (zero sensitive PII in payload)
  if new.to_status in ('pending_store', 'preparing', 'ready_for_pickup', 'on_the_way', 'delivered', 'rejected', 'cancelled') then
    v_title := case new.to_status
      when 'pending_store'    then 'تم استلام طلبك'
      when 'preparing'        then 'بدأ المتجر تحضير طلبك'
      when 'ready_for_pickup' then 'طلبك جاهز لاستلام المندوب'
      when 'on_the_way'       then 'المندوب في الطريق إليك'
      when 'delivered'        then 'تم توصيل طلبك بنجاح'
      when 'rejected'         then 'تم رفض الطلب'
      when 'cancelled'        then 'تم إلغاء الطلب'
    end;
    v_body := 'الطلب رقم #' || v_ord.order_no;

    insert into public.notifications (user_id, type, title, body, data)
    values (
      v_ord.customer_id,
      'order_update',
      v_title,
      v_body,
      jsonb_build_object('order_id', v_ord.id, 'order_no', v_ord.order_no, 'status', new.to_status)
    );
  end if;

  -- Notify store owner & managers when a new order enters pending_store
  if new.to_status = 'pending_store' then
    select owner_id into v_store_owner from public.stores where id = v_ord.store_id;
    if v_store_owner is not null then
      insert into public.notifications (user_id, type, title, body, data)
      values (
        v_store_owner,
        'order_update',
        'طلب جديد بانتظار القبول',
        'الطلب رقم #' || v_ord.order_no,
        jsonb_build_object('order_id', v_ord.id, 'order_no', v_ord.order_no, 'status', 'pending_store')
      );
    end if;
    insert into public.notifications (user_id, type, title, body, data)
    select
      se.user_id,
      'order_update',
      'طلب جديد بانتظار القبول',
      'الطلب رقم #' || v_ord.order_no,
      jsonb_build_object('order_id', v_ord.id, 'order_no', v_ord.order_no, 'status', 'pending_store')
    from public.store_employees se
    where se.store_id = v_ord.store_id and se.is_active = true and se.employee_role = 'manager'
      and se.user_id is distinct from v_store_owner;
  end if;

  -- Notify online couriers when an order is ready for pickup (no customer phone/PII)
  if new.to_status = 'ready_for_pickup' then
    insert into public.notifications (user_id, type, title, body, data)
    select
      dp.user_id,
      'assignment_offer',
      'طلب جاهز للاستلام',
      'منطقة ' || v_ord.zone_id || ' — طلب #' || v_ord.order_no,
      jsonb_build_object('order_id', v_ord.id, 'zone_id', v_ord.zone_id)
    from public.driver_profiles dp
    join public.profiles p on p.id = dp.user_id
    where dp.is_online = true and p.is_active = true and p.role = 'courier';
  end if;

  return new;
end $$;

drop trigger if exists trg_notify_on_order_history on public.order_history;
create trigger trg_notify_on_order_history
  after insert on public.order_history
  for each row execute function public.notify_on_order_history();

create or replace function public.unregister_device_token(p_fcm_token text)
returns void
language plpgsql
security definer
set search_path = public as $$
begin
  delete from public.device_tokens
  where user_id = auth.uid() and fcm_token = p_fcm_token;
end $$;
revoke all on function public.unregister_device_token(text) from public, anon;
grant execute on function public.unregister_device_token(text) to authenticated;

-- >>>>>>>>>> supabase/migrations/0016_admin_management_rpcs.sql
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

-- >>>>>>>>>> supabase/migrations/0017_employee_id_and_email_signup.sql
-- ShamOrder v4.0 — Employee ID Verification + No-OTP Email Customer Sign-Up
-- Non-destructive migration: preserves all existing rows in public.profiles.

-- 1) Add employee ID verification columns to public.profiles (safe defaults)
alter table public.profiles
  add column if not exists id_card_path text,
  add column if not exists id_card_status text not null default 'missing',
  add column if not exists id_card_uploaded_at timestamptz,
  add column if not exists id_card_reviewed_by uuid references public.profiles(id) on delete set null,
  add column if not exists id_card_reviewed_at timestamptz,
  add column if not exists id_card_rejection_reason text;

alter table public.profiles drop constraint if exists profiles_id_card_status_chk;
alter table public.profiles
  add constraint profiles_id_card_status_chk
  check (id_card_status in ('missing', 'pending', 'approved', 'rejected'));

-- 2) Allow public Email+Password customer sign-ups without OTP
-- Falls back to raw_user_meta_data->>'phone' when auth.users.phone is NULL.
-- Strictly forces role = 'customer' on public sign-ups.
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

  if v_phone is not null and v_phone ~ '^\+9639[0-9]{8}$' then
    insert into public.profiles (id, phone, full_name, role, is_active)
    values (new.id, v_phone, v_name, 'customer', true)
    on conflict (id) do nothing;
  end if;
  return new;
end $$;

-- 3) Private Storage bucket for employee ID photos
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values (
  'employee-ids',
  'employee-ids',
  false,
  5242880, -- 5 MB max
  array['image/jpeg', 'image/png', 'image/webp']
)
on conflict (id) do update
set public = false,
    file_size_limit = 5242880,
    allowed_mime_types = array['image/jpeg', 'image/png', 'image/webp'];

-- Employee may upload ONLY inside their own folder: <auth.uid()>/<filename>
drop policy if exists employee_ids_upload_own on storage.objects;
create policy employee_ids_upload_own on storage.objects
  for insert to authenticated
  with check (
    bucket_id = 'employee-ids'
    and (storage.foldername(name))[1] = auth.uid()::text
    and public.current_user_role() in ('courier', 'store_owner', 'store_employee', 'accountant')
  );

-- Employee may read own ID image; admin may read all employee ID images
drop policy if exists employee_ids_read_authorized on storage.objects;
create policy employee_ids_read_authorized on storage.objects
  for select to authenticated
  using (
    bucket_id = 'employee-ids'
    and (
      (storage.foldername(name))[1] = auth.uid()::text
      or public.current_user_role() = 'admin'
    )
  );

-- 4) RPC: employee records uploaded ID path (transitions status -> pending)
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
  if v_role not in ('courier', 'store_owner', 'store_employee', 'accountant') then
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

  return jsonb_build_object(
    'ok', true,
    'id_card_path', btrim(p_path),
    'id_card_status', 'pending'
  );
end $$;
revoke all on function public.record_employee_id_upload(text) from public, anon;
grant execute on function public.record_employee_id_upload(text) to authenticated;

-- 5) RPC: admin approves or rejects an employee ID card
create or replace function public.admin_review_employee_id(
  p_user_id uuid,
  p_status text,
  p_rejection_reason text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public as $$
declare
  v_uid uuid := auth.uid();
begin
  if public.current_user_role() <> 'admin' then
    raise exception 'Admin access required' using errcode = '42501';
  end if;
  if p_status not in ('approved', 'rejected') then
    raise exception 'Status must be approved or rejected';
  end if;

  update public.profiles
  set id_card_status = p_status,
      id_card_reviewed_by = v_uid,
      id_card_reviewed_at = now(),
      id_card_rejection_reason = case
        when p_status = 'rejected' then nullif(btrim(coalesce(p_rejection_reason, '')), '')
        else null
      end
  where id = p_user_id
    and role in ('courier', 'store_owner', 'store_employee', 'accountant');

  if not found then
    raise exception 'Employee profile not found';
  end if;

  insert into public.audit_logs (actor_id, action, target_table, target_id, new_data)
  values (
    v_uid,
    'admin_review_employee_id',
    'profiles',
    p_user_id::text,
    jsonb_build_object('status', p_status, 'reason', p_rejection_reason)
  );

  return jsonb_build_object('ok', true, 'user_id', p_user_id, 'id_card_status', p_status);
end $$;
revoke all on function public.admin_review_employee_id(uuid, text, text) from public, anon;
grant execute on function public.admin_review_employee_id(uuid, text, text) to authenticated;

-- 6) RPC: admin lists employees with ID verification status
create or replace function public.admin_list_employees()
returns table (
  id uuid,
  full_name text,
  phone text,
  role public.user_role,
  is_active boolean,
  id_card_path text,
  id_card_status text,
  id_card_uploaded_at timestamptz,
  id_card_rejection_reason text
)
language plpgsql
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
    p.is_active,
    p.id_card_path,
    p.id_card_status,
    p.id_card_uploaded_at,
    p.id_card_rejection_reason
  from public.profiles p
  where p.role in ('courier', 'store_owner', 'store_employee', 'accountant')
  order by
    case p.id_card_status
      when 'pending' then 0
      when 'rejected' then 1
      when 'missing' then 2
      else 3
    end,
    p.full_name asc;
end $$;
revoke all on function public.admin_list_employees() from public, anon;
grant execute on function public.admin_list_employees() to authenticated;

-- >>>>>>>>>> supabase/migrations/0018_staff_live_location.sql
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

-- >>>>>>>>>> supabase/migrations/0019_shamcash_qr_bucket.sql
-- ShamOrder v5.0 — Public Assets Bucket for ShamCash QR Code (Admin Write, Public Read)
-- Non-destructive migration: preserves all existing rows and buckets.

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values (
  'public-assets',
  'public-assets',
  true,
  5242880, -- 5 MB max
  array['image/jpeg', 'image/png', 'image/webp']
)
on conflict (id) do update
set public = true,
    file_size_limit = 5242880,
    allowed_mime_types = array['image/jpeg', 'image/png', 'image/webp'];

-- Anyone (customers, guests, staff) may read public assets such as ShamCash QR image
drop policy if exists public_assets_read_all on storage.objects;
create policy public_assets_read_all on storage.objects
  for select
  using (bucket_id = 'public-assets');

-- Only active Admin may upload / update / delete public assets
drop policy if exists public_assets_admin_insert on storage.objects;
create policy public_assets_admin_insert on storage.objects
  for insert to authenticated
  with check (
    bucket_id = 'public-assets'
    and public.current_user_role() = 'admin'
  );

drop policy if exists public_assets_admin_update on storage.objects;
create policy public_assets_admin_update on storage.objects
  for update to authenticated
  using (
    bucket_id = 'public-assets'
    and public.current_user_role() = 'admin'
  )
  with check (
    bucket_id = 'public-assets'
    and public.current_user_role() = 'admin'
  );

drop policy if exists public_assets_admin_delete on storage.objects;
create policy public_assets_admin_delete on storage.objects
  for delete to authenticated
  using (
    bucket_id = 'public-assets'
    and public.current_user_role() = 'admin'
  );

-- >>>>>>>>>> supabase/migrations/0020_security_fixes.sql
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
