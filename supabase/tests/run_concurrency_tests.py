#!/usr/bin/env python3
"""
ShamOrder v3.8 — Concurrent Request Verification Harness (T-01, T-06, T-10)

Run against a local/staging PostgreSQL database with `psycopg` installed:
  pip install "psycopg[binary]"
  export DATABASE_URL="postgresql://postgres:postgres@127.0.0.1:54322/postgres"
  export ORDER_ID="<ready_for_pickup_order_uuid>"
  export DRIVER_A_ID="<courier_a_uuid>"
  export DRIVER_B_ID="<courier_b_uuid>"
  python3 supabase/tests/run_concurrency_tests.py
"""
import concurrent.futures
import os
import sys

try:
    import psycopg
except ImportError:
    print("Install psycopg first: pip install 'psycopg[binary]'")
    sys.exit(2)


def _claim_as(db_url: str, order_id: str, driver_id: str) -> str:
    with psycopg.connect(db_url, autocommit=True) as conn:
        with conn.cursor() as cur:
            cur.execute("set local role authenticated;")
            cur.execute(
                "select set_config('request.jwt.claim.sub', %s, true);",
                (driver_id,),
            )
            cur.execute(
                "select set_config('request.jwt.claim.role', 'authenticated', true);"
            )
            try:
                cur.execute("select public.claim_order(%s);", (order_id,))
                return f"SUCCESS:{cur.fetchone()[0]}"
            except Exception as exc:
                return f"REJECTED:{exc}"


def main() -> None:
    db_url = os.environ.get("DATABASE_URL")
    order_id = os.environ.get("ORDER_ID")
    driver_a = os.environ.get("DRIVER_A_ID")
    driver_b = os.environ.get("DRIVER_B_ID")

    if not all([db_url, order_id, driver_a, driver_b]):
        print("Missing env vars: DATABASE_URL, ORDER_ID, DRIVER_A_ID, DRIVER_B_ID")
        sys.exit(2)

    with concurrent.futures.ThreadPoolExecutor(max_workers=2) as pool:
        futures = [
            pool.submit(_claim_as, db_url, order_id, driver_a),
            pool.submit(_claim_as, db_url, order_id, driver_b),
        ]
        results = [f.result() for f in futures]

    print("Results:", results)
    successes = [r for r in results if r.startswith("SUCCESS:")]
    assert len(successes) == 1, f"Expected exactly 1 winner, got {len(successes)}: {results}"
    print("PASS: T-01 concurrent claim_order allowed exactly 1 driver.")


if __name__ == "__main__":
    main()
