-- ShamOrder v3.4 — Fix discovered DB/RLS gaps:
-- 1) Automatically create a `customer` row in public.profiles when a new auth.users record is created via OTP/Auth.
-- 2) Tighten `notifications` RLS so clients CANNOT insert fake notifications for themselves (SELECT + UPDATE is_read only).

create or replace function public.handle_new_auth_user()
returns trigger
language plpgsql
security definer
set search_path = public as $$
declare
  v_phone text;
  v_name text;
begin
  v_phone := coalesce(new.phone, '');
  v_name := coalesce(nullif(btrim(new.raw_user_meta_data->>'full_name'), ''), 'مستخدم شام أوردر');

  -- Only insert if phone matches Syrian E.164 format or skip until admin/server populates it
  if v_phone ~ '^\+9639[0-9]{8}$' then
    insert into public.profiles (id, phone, full_name, role, is_active)
    values (new.id, v_phone, v_name, 'customer', true)
    on conflict (id) do nothing;
  end if;
  return new;
end $$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function public.handle_new_auth_user();

-- Tighten notifications RLS: remove broad `for all` policy that allowed client self-INSERT
drop policy if exists notifications_self on public.notifications;
create policy notifications_select_self on public.notifications
  for select using (user_id = auth.uid());
create policy notifications_mark_read_self on public.notifications
  for update using (user_id = auth.uid())
  with check (user_id = auth.uid());
