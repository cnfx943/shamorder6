-- ShamOrder 0020 — pgTAP: self-service privilege escalation must be impossible
-- Run: psql "$DATABASE_URL" -f supabase/tests/005_profile_guard_v20.sql
begin;
select plan(9);

-- fixtures (run as owner)
insert into auth.users (id, email, raw_user_meta_data)
values ('00000000-0000-0000-0000-0000000000a1', 'guard-test@example.com',
        '{"full_name":"Guard Test","phone":"+963900000099"}'::jsonb)
on conflict (id) do nothing;

select ok(
  exists (select 1 from public.profiles where id = '00000000-0000-0000-0000-0000000000a1'),
  'signup trigger always creates a profile'
);

set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000000a1","role":"authenticated"}', true);

select throws_ok($$update public.profiles set role = 'admin' where id = auth.uid()$$,
  null, null, 'client cannot promote itself to admin');
select throws_ok($$update public.profiles set is_active = true where id = auth.uid()$$,
  null, null, 'client cannot touch is_active (permission denied or guard)');
select throws_ok($$update public.profiles set id_card_status = 'approved' where id = auth.uid()$$,
  null, null, 'client cannot self-approve ID card');
select throws_ok($$update public.profiles set id_card_reviewed_by = id where id = auth.uid()$$,
  null, null, 'client cannot forge reviewer');
select throws_ok($$update public.profiles set is_on_duty = true where id = auth.uid()$$,
  null, null, 'client cannot set duty directly');
select throws_ok($$update public.profiles set last_location = ST_SetSRID(ST_MakePoint(36.3, 33.5), 4326)::geography where id = auth.uid()$$,
  null, null, 'client cannot write location directly');
select lives_ok($$update public.profiles set full_name = 'Renamed' where id = auth.uid()$$,
  'client can still change its own display name');
reset role;

select ok(
  not has_table_privilege('authenticated', 'public.profiles', 'UPDATE')
  or has_column_privilege('authenticated', 'public.profiles', 'role', 'UPDATE') = false,
  'authenticated has no UPDATE privilege on profiles.role'
);

select * from finish();
rollback;
