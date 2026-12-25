-- ShamOrder v3.8 — pgTAP Financial Integrity, Ledger & GPS Retention Tests (T-05, T-06, T-07, T-19, T-20)
-- Run locally: psql "$DATABASE_URL" -f supabase/tests/004_financial_and_gps.sql

begin;
select plan(10);

-- 1. Uniqueness indexes for payment & settlement references (T-05, T-06)
select has_index('public', 'sham_cash_references', 'idx_sham_cash_unique_ref',
  'Unique normalized ShamCash reference index exists');
select has_index('public', 'financial_transactions', 'idx_fin_tx_unique_receipt_ref',
  'Unique settlement receipt_ref index exists');

-- 2. Immutability triggers on append-only tables (T-07)
select ok(
  exists (
    select 1 from pg_trigger
    where tgname = 'trg_fin_tx_immutable' and not tgisinternal
  ),
  'financial_transactions immutability trigger active'
);
select ok(
  exists (
    select 1 from pg_trigger
    where tgname = 'trg_order_history_immutable' and not tgisinternal
  ),
  'order_history immutability trigger active'
);
select ok(
  exists (
    select 1 from pg_trigger
    where tgname = 'trg_audit_logs_immutable' and not tgisinternal
  ),
  'audit_logs immutability trigger active'
);

-- 3. Reconciliation RPCs denied to anon (T-07)
select ok(
  not has_function_privilege('anon', 'public.reconcile_driver_balances()', 'EXECUTE'),
  'anon denied reconcile_driver_balances'
);
select ok(
  not has_function_privilege('anon', 'public.reconcile_store_balances()', 'EXECUTE'),
  'anon denied reconcile_store_balances'
);

-- 4. Order financial CHECK constraints exist (T-03)
select ok(
  exists (
    select 1 from pg_constraint
    where conname = 'orders_total_chk' and conrelid = 'public.orders'::regclass
  ),
  'orders_total_chk constraint exists'
);
select ok(
  exists (
    select 1 from pg_constraint
    where conname = 'orders_store_split_chk' and conrelid = 'public.orders'::regclass
  ),
  'orders_store_split_chk constraint exists'
);

-- 5. Retention cleanup function restricted to service_role (T-20)
select ok(
  not has_function_privilege('authenticated', 'public.prune_old_security_data()', 'EXECUTE'),
  'authenticated denied prune_old_security_data'
);

select * from finish();
rollback;
