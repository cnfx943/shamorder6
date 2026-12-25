-- ShamOrder v3.8 — pgTAP Authorization, Security & State Machine Matrix (T-02, T-03, T-04, T-08, T-09, T-15, T-16)
-- Run locally: psql "$DATABASE_URL" -f supabase/tests/003_authz_and_security_matrix.sql

begin;
select plan(16);

-- 1. Anon denied all privileged RPCs (T-04, T-09)
select ok(
  not has_function_privilege('anon', 'public.place_order(uuid, uuid, double precision, double precision, text, text, public.payment_method, text, text, jsonb, uuid, text)', 'EXECUTE'),
  'anon denied place_order'
);
select ok(
  not has_function_privilege('anon', 'public.admin_assign_driver(uuid, uuid, text)', 'EXECUTE'),
  'anon denied admin_assign_driver'
);
select ok(
  not has_function_privilege('anon', 'public.release_order_assignment(uuid, text)', 'EXECUTE'),
  'anon denied release_order_assignment'
);
select ok(
  not has_function_privilege('anon', 'public.admin_update_fee_rule(text, bigint, bigint, bigint, bigint, numeric)', 'EXECUTE'),
  'anon denied admin_update_fee_rule'
);
select ok(
  not has_function_privilege('anon', 'public.record_driver_location(uuid, double precision, double precision, real)', 'EXECUTE'),
  'anon denied record_driver_location'
);
select ok(
  not has_function_privilege('anon', 'public.get_order_latest_location(uuid)', 'EXECUTE'),
  'anon denied get_order_latest_location'
);

-- 2. Internal audit helper denied to all client roles
select ok(
  not has_function_privilege('authenticated', 'public.write_audit_log(uuid, text, text, text, jsonb, jsonb)', 'EXECUTE'),
  'authenticated denied write_audit_log'
);

-- 3. RLS enabled on otp_request_logs & api_rate_limits
select ok(
  (select bool_and(c.relrowsecurity)
   from pg_class c
   join pg_namespace n on n.oid = c.relnamespace
   where n.nspname = 'public'
     and c.relname in ('otp_request_logs', 'api_rate_limits')),
  'RLS enabled on otp_request_logs and api_rate_limits'
);

-- 4. No broad FOR UPDATE policy remains on notifications (T-02)
select ok(
  not exists (
    select 1 from pg_policies
    where schemaname = 'public'
      and tablename = 'notifications'
      and policyname = 'notifications_mark_read_self'
  ),
  'Broad notifications_mark_read_self UPDATE policy removed'
);

-- 5. Complete Order State Machine checks (T-16)
select ok(public.is_valid_order_transition('pending_payment', 'pending_store'), 'pending_payment -> pending_store allowed');
select ok(public.is_valid_order_transition('preparing', 'ready_for_pickup'), 'preparing -> ready_for_pickup allowed');
select ok(public.is_valid_order_transition('ready_for_pickup', 'on_the_way'), 'ready_for_pickup -> on_the_way allowed');
select ok(public.is_valid_order_transition('on_the_way', 'delivered'), 'on_the_way -> delivered allowed');
select ok(not public.is_valid_order_transition('pending_payment', 'ready_for_pickup'), 'pending_payment -> ready_for_pickup forbidden');
select ok(not public.is_valid_order_transition('cancelled', 'preparing'), 'cancelled -> preparing forbidden');
select ok(not public.is_valid_order_transition('delivered', 'cancelled'), 'delivered -> cancelled forbidden');

select * from finish();
rollback;
