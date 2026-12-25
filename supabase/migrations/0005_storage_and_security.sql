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
