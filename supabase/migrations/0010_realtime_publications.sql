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
