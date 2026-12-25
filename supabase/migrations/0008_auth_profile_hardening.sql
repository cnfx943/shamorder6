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
