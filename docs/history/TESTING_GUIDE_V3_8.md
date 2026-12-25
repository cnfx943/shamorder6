# ShamOrder v3.8 — Testing Execution Guide

Run these commands locally after setting up Supabase CLI, PostgreSQL (`psql`), and Flutter:

## Gate 1 — Database & Security Tests (P0)
```bash
supabase db reset
psql "$DATABASE_URL" -f supabase/tests/001_security_rls_and_rpc.sql
psql "$DATABASE_URL" -f supabase/tests/002_v37_security_and_integrity.sql
psql "$DATABASE_URL" -f supabase/tests/003_authz_and_security_matrix.sql
psql "$DATABASE_URL" -f supabase/tests/004_financial_and_gps.sql
```

## Gate 1 — Simultaneous Driver Claim Test (T-01)
```bash
export DATABASE_URL="postgresql://postgres:postgres@127.0.0.1:54322/postgres"
export ORDER_ID="<ready_for_pickup_order_uuid>"
export DRIVER_A_ID="<online_courier_a_uuid>"
export DRIVER_B_ID="<online_courier_b_uuid>"
python3 supabase/tests/run_concurrency_tests.py
```

## Gate 2 — Flutter Unit & Widget Tests
```bash
flutter pub get
flutter analyze
flutter test
```
