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
