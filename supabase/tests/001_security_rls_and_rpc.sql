-- ShamOrder v3.2 — pgTAP Security, RLS, Immutability & RPC Tests
-- Run locally: psql "$DATABASE_URL" -f supabase/tests/001_security_rls_and_rpc.sql
-- Status: NOT executed in sandbox (psql unavailable).

begin;
select plan(12);

-- 1. Required new tables exist
select has_table('public', 'store_employees', 'store_employees table exists');
select has_table('public', 'delivery_assignments', 'delivery_assignments table exists');
select has_table('public', 'sham_cash_references', 'sham_cash_references table exists');
select has_table('public', 'financial_transactions', 'financial_transactions table exists');

-- 2. RLS is enabled on sensitive tables
select ok(
  (select bool_and(c.relrowsecurity)
   from pg_class c
   join pg_namespace n on n.oid = c.relnamespace
   where n.nspname = 'public'
     and c.relname in (
       'profiles', 'orders', 'order_items', 'payments',
       'sham_cash_references', 'driver_balances', 'store_balances',
       'financial_transactions', 'delivery_assignments', 'audit_logs',
       'notifications', 'delivery_addresses', 'shopping_carts'
     )),
  'RLS enabled on all sensitive tables'
);

-- 3. courier_available_orders uses security_invoker = true
select ok(
  exists (
    select 1 from pg_class c
    join pg_namespace n on n.oid = c.relnamespace
    where n.nspname = 'public'
      and c.relname = 'courier_available_orders'
      and 'security_invoker=true' = any(coalesce(c.reloptions, array[]::text[]))
  ),
  'courier_available_orders view enforces security_invoker=true'
);

-- 4. Anon cannot execute privileged mutating RPCs
select ok(
  not has_function_privilege('anon', 'public.verify_shamcash_payment(uuid, boolean, text)', 'EXECUTE'),
  'anon denied verify_shamcash_payment'
);
select ok(
  not has_function_privilege('anon', 'public.claim_order(uuid)', 'EXECUTE'),
  'anon denied claim_order'
);
select ok(
  not has_function_privilege('anon', 'public.settle_driver_cash(uuid, bigint, text, uuid)', 'EXECUTE'),
  'anon denied settle_driver_cash'
);
select ok(
  not has_function_privilege('anon', 'public.topup_driver_balance(uuid, bigint, text, uuid)', 'EXECUTE'),
  'anon denied topup_driver_balance'
);
select ok(
  not has_function_privilege('anon', 'public.settle_store_balance(uuid, bigint, text, uuid)', 'EXECUTE'),
  'anon denied settle_store_balance'
);

-- 5. Partial unique index prevents multiple active assignments per order
select has_index('public', 'delivery_assignments', 'idx_one_active_assignment_per_order',
  'Single active driver assignment index exists');

select * from finish();
rollback;
