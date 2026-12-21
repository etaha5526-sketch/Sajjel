-- Test helpers (local/CI database only; never part of migrations).
-- Runs first (file name order) and is NOT rolled back, so later files can use
-- the `tests` schema. Idempotent.
create extension if not exists pgtap with schema extensions;
create schema if not exists tests;
grant usage on schema tests to anon, authenticated, service_role;

create table if not exists tests.fx (key text primary key, id uuid not null);
grant select on tests.fx to anon, authenticated, service_role;

-- Fixture id by name.
create or replace function tests.id(p_key text) returns uuid
language sql stable as $$ select id from tests.fx where key = p_key $$;

create or replace function tests.create_user(p_key text) returns uuid
language plpgsql as $$
declare uid uuid := gen_random_uuid();
begin
  insert into auth.users (id, instance_id, aud, role, email, encrypted_password,
                          email_confirmed_at, raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
  values (uid, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated',
          p_key || '@test.invalid', '', now(), '{}', '{}', now(), now());
  insert into tests.fx values (p_key, uid);
  return uid;
end $$;

-- Act as a signed-in user (optionally with MFA, aal2).
create or replace function tests.as_user(p_key text, p_aal text default 'aal1') returns void
language plpgsql as $$
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', tests.id(p_key), 'role', 'authenticated', 'aal', p_aal)::text, true);
  perform set_config('role', 'authenticated', true);
end $$;

create or replace function tests.as_anon() returns void
language plpgsql as $$
begin
  perform set_config('request.jwt.claims', '{"role":"anon"}', true);
  perform set_config('role', 'anon', true);
end $$;

create or replace function tests.as_service() returns void
language plpgsql as $$
begin
  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
  perform set_config('role', 'service_role', true);
end $$;

create or replace function tests.as_postgres() returns void
language plpgsql as $$
begin
  perform set_config('request.jwt.claims', '', true);
  perform set_config('role', 'postgres', true);
end $$;

-- Two centers, staff with different permissions, a teacher in both centers,
-- a teacher in none, one activated student per center, a platform admin.
create or replace function tests.seed_world() returns void
language plpgsql as $$
declare a uuid; b uuid;
begin
  perform tests.create_user('admin');
  insert into public.accounts (user_id, kind, username, display_name)
  values (tests.id('admin'), 'platform_admin', 'admin1', 'Admin');

  insert into public.centers (code, name) values ('centera', 'Center A') returning id into a;
  insert into public.centers (code, name) values ('centerb', 'Center B') returning id into b;
  insert into tests.fx values ('A', a), ('B', b);

  perform tests.create_user('ownerA');
  perform tests.create_user('ownerB');
  perform tests.create_user('staffA1');  -- students.read
  perform tests.create_user('staffA2');  -- students.read + write + reset_password
  perform tests.create_user('staffA3');  -- no permissions
  perform tests.create_user('staffB1');  -- all student perms, center B
  perform tests.create_user('teacherT');   -- member of A and B
  perform tests.create_user('teacherT2');  -- member of none
  perform tests.create_user('studentSA');
  perform tests.create_user('studentSB');

  insert into public.accounts (user_id, kind, username, display_name) values
    (tests.id('ownerA'), 'center_owner', 'owner.a', 'Owner A'),
    (tests.id('ownerB'), 'center_owner', 'owner.b', 'Owner B'),
    (tests.id('staffA1'), 'center_staff', 'staff.a1', 'Staff A1'),
    (tests.id('staffA2'), 'center_staff', 'staff.a2', 'Staff A2'),
    (tests.id('staffA3'), 'center_staff', 'staff.a3', 'Staff A3'),
    (tests.id('staffB1'), 'center_staff', 'staff.b1', 'Staff B1'),
    (tests.id('teacherT'), 'teacher', 'teacher.t', 'Teacher T'),
    (tests.id('teacherT2'), 'teacher', 'teacher.t2', 'Teacher T2');
  insert into public.accounts (user_id, kind, display_name) values
    (tests.id('studentSA'), 'student', 'Student SA'),
    (tests.id('studentSB'), 'student', 'Student SB');

  insert into public.center_members (center_id, user_id, role) values
    (a, tests.id('ownerA'), 'center_owner'),
    (b, tests.id('ownerB'), 'center_owner'),
    (a, tests.id('staffA1'), 'center_staff'),
    (a, tests.id('staffA2'), 'center_staff'),
    (a, tests.id('staffA3'), 'center_staff'),
    (b, tests.id('staffB1'), 'center_staff'),
    (a, tests.id('teacherT'), 'teacher'),
    (b, tests.id('teacherT'), 'teacher');

  insert into public.staff_permissions (center_id, user_id, permission) values
    (a, tests.id('staffA1'), 'students.read'),
    (a, tests.id('staffA2'), 'students.read'),
    (a, tests.id('staffA2'), 'students.write'),
    (a, tests.id('staffA2'), 'students.reset_password'),
    (b, tests.id('staffB1'), 'students.read'),
    (b, tests.id('staffB1'), 'students.write'),
    (b, tests.id('staffB1'), 'students.reset_password');

  insert into public.teachers (user_id, teacher_code, full_name, phone) values
    (tests.id('teacherT'), private.new_teacher_code(), 'Teacher T', '01000000001'),
    (tests.id('teacherT2'), private.new_teacher_code(), 'Teacher T2', '01000000002');

  insert into public.students (center_id, student_number, user_id, full_name)
  values (a, 1001, tests.id('studentSA'), 'Student SA') returning id into a;
  insert into tests.fx values ('SA', a);
  insert into public.students (center_id, student_number, user_id, full_name)
  values (b, 1001, tests.id('studentSB'), 'Student SB') returning id into b;
  insert into tests.fx values ('SB', b);
end $$;

-- Number of rows changed by a statement, run with the CURRENT role (RLS applies).
create or replace function tests.rows_affected(p_sql text) returns integer
language plpgsql as $$
declare n integer;
begin
  execute p_sql;
  get diagnostics n = row_count;
  return n;
end $$;

grant execute on all functions in schema tests to anon, authenticated, service_role;

select plan(1);
select has_function('tests', 'seed_world', 'test helpers installed');
select * from finish();
