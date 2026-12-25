-- ShamOrder v3.7 — pgTAP Verification Suite (Milestones 1–10)
-- Run locally: psql "$DATABASE_URL" -f supabase/tests/002_v37_security_and_integrity.sql

begin;
select plan(12);

-- M1: Audit helper & unique order item guard
select has_function('public', 'write_audit_log', array['uuid', 'text', 'text', 'text', 'jsonb', 'jsonb'],
  'write_audit_log helper exists');
select has_index('public', 'order_items', 'idx_order_items_unique_menu',
  'order_items unique menu index exists');

-- M2: OTP rate limit table
select has_table('public', 'otp_request_logs', 'otp_request_logs table exists');

-- M3: require_role guard & revoked courier view
select has_function('public', 'require_role', array['public.user_role[]'],
  'require_role helper exists');
select ok(
  not has_table_privilege('authenticated', 'public.courier_available_orders', 'SELECT'),
  'authenticated denied direct select on courier_available_orders view'
);

-- M5: Order state machine trigger
select ok(public.is_valid_order_transition('pending_store', 'preparing'),
  'pending_store -> preparing allowed');
select ok(not public.is_valid_order_transition('delivered', 'preparing'),
  'delivered -> preparing forbidden');

-- M6: Driver assignment limits & dispatch RPCs
select has_column('public', 'driver_profiles', 'max_active_orders',
  'driver_profiles.max_active_orders exists');
select has_function('public', 'admin_assign_driver', array['uuid', 'uuid', 'text'],
  'admin_assign_driver RPC exists');

-- M7: Financial reconciliation RPCs
select has_function('public', 'reconcile_driver_balances', array[]::text[],
  'reconcile_driver_balances exists');

-- M8: Location tracking RPC
select has_function('public', 'record_driver_location', array['uuid', 'double precision', 'double precision', 'real'],
  'record_driver_location RPC exists');

-- M10: Admin fee rule versioning RPC
select has_function('public', 'admin_update_fee_rule', array['text', 'bigint', 'bigint', 'bigint', 'bigint', 'numeric'],
  'admin_update_fee_rule RPC exists');

select * from finish();
rollback;
