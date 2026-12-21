-- Phase 1: identity and tenancy core.
-- Tables: centers, accounts, center_members, staff_permissions, teachers,
-- students, feature_flags, audit_log (partitioned). Private: counters,
-- student activation codes, rate limits. Helpers for RLS, custom access token
-- hook, service RPCs (Edge Functions only) and user RPCs.
--
-- Rules (CLAUDE.md §4–§6): RLS forced on every public table, default deny,
-- explicit grants, privileged writes only through RPCs that re-check
-- authorization, audit for every account/permission action.

create extension if not exists pg_cron with schema pg_catalog;

-- ---------------------------------------------------------------------------
-- Types
-- ---------------------------------------------------------------------------
create type public.app_role as enum (
  'platform_admin', 'center_owner', 'center_staff', 'teacher', 'student',
  'guardian' -- reserved, no login yet (CLAUDE.md §13)
);

create type public.member_role as enum ('center_owner', 'center_staff', 'teacher');

create type public.center_status as enum ('active', 'suspended');

create type public.staff_permission as enum (
  'students.read', 'students.write', 'students.reset_password',
  'attendance.record', 'attendance.edit', 'catalog.manage', 'teachers.invite',
  'payments.collect', 'payments.void', 'receipts.print', 'accounting.view',
  'exams.manage', 'cashbox.manage', 'guardians.manage', 'reports.view'
);

-- ---------------------------------------------------------------------------
-- Tables
-- ---------------------------------------------------------------------------
create table public.centers (
  id uuid primary key default gen_random_uuid(),
  -- Typed by students at login. Not a secret (activation codes protect accounts).
  code text not null unique check (code ~ '^[a-z0-9]{4,12}$'),
  name text not null check (char_length(btrim(name)) between 2 and 120),
  timezone text not null default 'Africa/Cairo',
  status public.center_status not null default 'active',
  require_activation_code boolean not null default true,       -- A8
  teachers_can_record_attendance boolean not null default true, -- A5
  created_by uuid,
  created_at timestamptz not null default now(),
  updated_by uuid,
  updated_at timestamptz not null default now()
);
comment on table public.centers is 'Tenants. Created only by the platform admin through an Edge Function.';

create table public.accounts (
  user_id uuid primary key references auth.users (id) on delete cascade,
  kind public.app_role not null,
  -- Login name for admin/owner/staff/teacher; students log in with center code + number.
  username text unique check (username ~ '^[a-z0-9._-]{4,32}$'),
  display_name text not null check (char_length(btrim(display_name)) between 1 and 120),
  must_change_password boolean not null default false,
  disabled_at timestamptz,
  created_by uuid,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint accounts_username_by_kind check ((kind = 'student') = (username is null)),
  constraint accounts_kind_not_guardian check (kind <> 'guardian')
);
comment on table public.accounts is 'One row per login. The synthetic auth email is never shown.';

create table public.center_members (
  center_id uuid not null references public.centers (id),
  user_id uuid not null references public.accounts (user_id),
  role public.member_role not null,
  created_by uuid,
  created_at timestamptz not null default now(),
  deleted_by uuid,
  deleted_at timestamptz,
  primary key (center_id, user_id)
);
create index center_members_user_idx on public.center_members (user_id) where deleted_at is null;
-- One owner login per center; an owner/staff login belongs to exactly one center.
create unique index center_members_one_owner on public.center_members (center_id)
  where role = 'center_owner' and deleted_at is null;
create unique index center_members_single_center_staff on public.center_members (user_id)
  where role in ('center_owner', 'center_staff') and deleted_at is null;

create table public.staff_permissions (
  center_id uuid not null,
  user_id uuid not null,
  permission public.staff_permission not null,
  granted_by uuid,
  granted_at timestamptz not null default now(),
  primary key (center_id, user_id, permission),
  foreign key (center_id, user_id) references public.center_members (center_id, user_id)
);
create index staff_permissions_user_idx on public.staff_permissions (user_id, center_id);

create table public.teachers (
  user_id uuid primary key references public.accounts (user_id),
  -- Permanent, unguessable: 9 Crockford base32 chars + 1 check char.
  teacher_code text not null unique check (teacher_code ~ '^[0-9A-HJKMNP-TV-Z]{9}[0-9A-HJKMNP-TV-Z*~$=U]$'),
  full_name text not null check (char_length(btrim(full_name)) between 2 and 120),
  phone text not null check (phone ~ '^\+?[0-9]{8,15}$'),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table public.students (
  id uuid primary key default gen_random_uuid(),
  center_id uuid not null references public.centers (id),
  student_number bigint not null check (student_number between 1 and 999999999),
  user_id uuid unique references public.accounts (user_id),
  full_name text not null check (char_length(btrim(full_name)) between 2 and 120),
  grade text check (grade is null or char_length(grade) <= 60),
  phone text check (phone is null or phone ~ '^\+?[0-9]{8,15}$'),
  created_by uuid,
  created_at timestamptz not null default now(),
  updated_by uuid,
  updated_at timestamptz not null default now(),
  deleted_at timestamptz,
  unique (center_id, student_number)
);
create index students_center_created_idx on public.students (center_id, created_at desc, id)
  where deleted_at is null;

create table public.feature_flags (
  id bigint generated always as identity primary key,
  center_id uuid references public.centers (id),
  key text not null check (key ~ '^[a-z][a-z0-9_]{1,40}$'),
  enabled boolean not null default false,
  updated_by uuid,
  updated_at timestamptz not null default now(),
  unique nulls not distinct (center_id, key)
);

-- Append-only audit log, partitioned by month (CLAUDE.md §4). Partitions live
-- in schema private (not exposed); clients read through the parent's RLS.
create table public.audit_log (
  id bigint generated always as identity,
  created_at timestamptz not null default now(),
  center_id uuid,
  actor_id uuid,
  actor_role public.app_role,
  action text not null check (action ~ '^[a-z_]+(\.[a-z_]+)+$'),
  entity text not null,
  entity_id text,
  summary jsonb not null default '{}'::jsonb,
  request_id text,
  primary key (id, created_at)
) partition by range (created_at);
create index audit_log_center_idx on public.audit_log (center_id, created_at desc);
create index audit_log_actor_idx on public.audit_log (actor_id, created_at desc);

-- Private tables: never exposed, no grants to API roles.
create table private.counters (
  center_id uuid not null references public.centers (id),
  name text not null,
  value bigint not null default 0,
  primary key (center_id, name)
);

create table private.student_activation_codes (
  student_id uuid primary key references public.students (id) on delete cascade,
  center_id uuid not null references public.centers (id),
  code_hash text not null,
  expires_at timestamptz not null,
  used_at timestamptz,
  created_by uuid,
  created_at timestamptz not null default now()
);

create table private.rate_limits (
  bucket text primary key,
  window_started_at timestamptz not null default now(),
  hits integer not null default 0,
  lock_count integer not null default 0,
  locked_until timestamptz,
  updated_at timestamptz not null default now()
);

-- ---------------------------------------------------------------------------
-- RLS: enabled and forced everywhere in public (guard test 000).
-- ---------------------------------------------------------------------------
alter table public.centers           enable row level security;
alter table public.accounts          enable row level security;
alter table public.center_members    enable row level security;
alter table public.staff_permissions enable row level security;
alter table public.teachers          enable row level security;
alter table public.students          enable row level security;
alter table public.feature_flags     enable row level security;
alter table public.audit_log         enable row level security;
alter table public.centers           force row level security;
alter table public.accounts          force row level security;
alter table public.center_members    force row level security;
alter table public.staff_permissions force row level security;
alter table public.teachers          force row level security;
alter table public.students          force row level security;
alter table public.feature_flags     force row level security;
alter table public.audit_log         force row level security;

-- ---------------------------------------------------------------------------
-- Helpers for policies (SECURITY DEFINER so policies do not recurse through
-- RLS; search_path pinned; execute granted to authenticated only).
-- ---------------------------------------------------------------------------
create function private.current_aal() returns text
language sql stable set search_path = '' as $$
  select coalesce((select auth.jwt()) ->> 'aal', 'aal1')
$$;

create function private.is_platform_admin() returns boolean
language sql stable security definer set search_path = '' as $$
  select (select private.current_aal()) = 'aal2'
     and exists (
       select 1 from public.accounts a
       where a.user_id = (select auth.uid())
         and a.kind = 'platform_admin' and a.disabled_at is null)
$$;

-- Active memberships of the caller in active centers (disabled accounts get none).
create function private.my_member_center_ids() returns setof uuid
language sql stable security definer set search_path = '' as $$
  select m.center_id
  from public.center_members m
  join public.centers c on c.id = m.center_id and c.status = 'active'
  join public.accounts a on a.user_id = m.user_id and a.disabled_at is null
  where m.user_id = (select auth.uid()) and m.deleted_at is null
$$;

create function private.my_owned_center_ids() returns setof uuid
language sql stable security definer set search_path = '' as $$
  select m.center_id
  from public.center_members m
  join public.centers c on c.id = m.center_id and c.status = 'active'
  join public.accounts a on a.user_id = m.user_id and a.disabled_at is null
  where m.user_id = (select auth.uid()) and m.deleted_at is null
    and m.role = 'center_owner'
$$;

-- Centers where the caller is owner, or staff holding the given permission.
create function private.centers_with_permission(p public.staff_permission) returns setof uuid
language sql stable security definer set search_path = '' as $$
  select m.center_id
  from public.center_members m
  join public.centers c on c.id = m.center_id and c.status = 'active'
  join public.accounts a on a.user_id = m.user_id and a.disabled_at is null
  where m.user_id = (select auth.uid()) and m.deleted_at is null
    and (m.role = 'center_owner'
         or (m.role = 'center_staff' and exists (
               select 1 from public.staff_permissions sp
               where sp.center_id = m.center_id and sp.user_id = m.user_id
                 and sp.permission = p)))
$$;

create function private.my_student_center_id() returns uuid
language sql stable security definer set search_path = '' as $$
  select s.center_id
  from public.students s
  join public.centers c on c.id = s.center_id and c.status = 'active'
  join public.accounts a on a.user_id = s.user_id and a.disabled_at is null
  where s.user_id = (select auth.uid()) and s.deleted_at is null
$$;

-- Users who are members of centers the caller owns.
create function private.my_center_member_user_ids() returns setof uuid
language sql stable security definer set search_path = '' as $$
  select m.user_id from public.center_members m
  where m.deleted_at is null
    and m.center_id in (select private.my_owned_center_ids())
$$;

revoke all on function private.current_aal() from public;
revoke all on function private.is_platform_admin() from public;
revoke all on function private.my_member_center_ids() from public;
revoke all on function private.my_owned_center_ids() from public;
revoke all on function private.centers_with_permission(public.staff_permission) from public;
revoke all on function private.my_student_center_id() from public;
revoke all on function private.my_center_member_user_ids() from public;
grant execute on function private.current_aal() to authenticated;
grant execute on function private.is_platform_admin() to authenticated;
grant execute on function private.my_member_center_ids() to authenticated;
grant execute on function private.my_owned_center_ids() to authenticated;
grant execute on function private.centers_with_permission(public.staff_permission) to authenticated;
grant execute on function private.my_student_center_id() to authenticated;
grant execute on function private.my_center_member_user_ids() to authenticated;

-- ---------------------------------------------------------------------------
-- Audit and bookkeeping helpers (internal)
-- ---------------------------------------------------------------------------
create function private.request_id() returns text
language sql stable set search_path = '' as $$
  select nullif(current_setting('request.headers', true), '')::json ->> 'x-request-id'
$$;

-- Writes one audit row. p_actor defaults to the caller. Never pass secrets.
create function private.write_audit(
  p_center_id uuid, p_action text, p_entity text, p_entity_id text,
  p_summary jsonb default '{}'::jsonb, p_actor uuid default null
) returns void
language sql security definer set search_path = '' as $$
  insert into public.audit_log (center_id, actor_id, actor_role, action, entity, entity_id, summary, request_id)
  select p_center_id, coalesce(p_actor, (select auth.uid())),
         (select a.kind from public.accounts a where a.user_id = coalesce(p_actor, (select auth.uid()))),
         p_action, p_entity, p_entity_id, coalesce(p_summary, '{}'::jsonb), private.request_id()
$$;
revoke all on function private.write_audit(uuid, text, text, text, jsonb, uuid) from public;

create function private.touch_updated() returns trigger
language plpgsql set search_path = '' as $$
begin
  new.updated_at := now();
  if to_jsonb(new) ? 'updated_by' then
    new := jsonb_populate_record(new, jsonb_build_object('updated_by', (select auth.uid())));
  end if;
  return new;
end $$;
revoke all on function private.touch_updated() from public;

create trigger centers_touch before update on public.centers
  for each row execute function private.touch_updated();
create trigger accounts_touch before update on public.accounts
  for each row execute function private.touch_updated();
create trigger teachers_touch before update on public.teachers
  for each row execute function private.touch_updated();
create trigger students_touch before update on public.students
  for each row execute function private.touch_updated();
create trigger feature_flags_touch before update on public.feature_flags
  for each row execute function private.touch_updated();

-- Audit triggers for direct (RLS-guarded) writes by clients.
create function private.audit_staff_permissions() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if tg_op = 'INSERT' then
    perform private.write_audit(new.center_id, 'staff_permission.grant', 'center_member',
      new.user_id::text, jsonb_build_object('permission', new.permission));
    return new;
  else
    perform private.write_audit(old.center_id, 'staff_permission.revoke', 'center_member',
      old.user_id::text, jsonb_build_object('permission', old.permission));
    return old;
  end if;
end $$;
revoke all on function private.audit_staff_permissions() from public;
create trigger staff_permissions_audit after insert or delete on public.staff_permissions
  for each row execute function private.audit_staff_permissions();

create function private.audit_center_update() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  perform private.write_audit(new.id, 'center.update', 'center', new.id::text,
    jsonb_build_object(
      'name_changed', new.name is distinct from old.name,
      'status', jsonb_build_object('from', old.status, 'to', new.status),
      'require_activation_code', new.require_activation_code,
      'teachers_can_record_attendance', new.teachers_can_record_attendance));
  return new;
end $$;
revoke all on function private.audit_center_update() from public;
create trigger centers_audit after update on public.centers
  for each row execute function private.audit_center_update();

create function private.audit_student_update() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  -- Field names only; personal values are never written to the audit log.
  perform private.write_audit(new.center_id, 'student.update', 'student', new.id::text,
    jsonb_build_object('fields', (
      select coalesce(jsonb_agg(k), '[]'::jsonb) from jsonb_object_keys(to_jsonb(new)) k
      where k in ('full_name', 'grade', 'phone', 'deleted_at')
        and to_jsonb(new) -> k is distinct from to_jsonb(old) -> k)));
  return new;
end $$;
revoke all on function private.audit_student_update() from public;
create trigger students_audit after update on public.students
  for each row execute function private.audit_student_update();

create function private.audit_feature_flags() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  perform private.write_audit(new.center_id, 'feature_flag.set', 'feature_flag', new.key,
    jsonb_build_object('enabled', new.enabled));
  return new;
end $$;
revoke all on function private.audit_feature_flags() from public;
create trigger feature_flags_audit after insert or update on public.feature_flags
  for each row execute function private.audit_feature_flags();

-- ---------------------------------------------------------------------------
-- Audit log partitions (pg_cron keeps 3 months ahead)
-- ---------------------------------------------------------------------------
create function private.ensure_monthly_partitions(p_parent text, p_months_ahead integer)
returns void
language plpgsql security definer set search_path = '' as $$
declare
  m date;
  part text;
begin
  if p_parent not in ('audit_log') then
    raise exception 'unsupported parent %', p_parent;
  end if;
  for i in 0..greatest(p_months_ahead, 0) loop
    m := (date_trunc('month', now() at time zone 'UTC') + make_interval(months => i))::date;
    part := format('%s_y%sm%s', p_parent, to_char(m, 'YYYY'), to_char(m, 'MM'));
    if to_regclass(format('private.%I', part)) is null then
      execute format(
        'create table private.%I partition of public.%I for values from (%L) to (%L)',
        part, p_parent, m::timestamptz, (m + interval '1 month')::timestamptz);
    end if;
  end loop;
end $$;
revoke all on function private.ensure_monthly_partitions(text, integer) from public;

select private.ensure_monthly_partitions('audit_log', 3);
select cron.schedule('ensure-monthly-partitions', '17 2 * * *',
  $$select private.ensure_monthly_partitions('audit_log', 3)$$);

-- Old, unlocked rate-limit buckets are housekeeping data only.
select cron.schedule('rate-limits-cleanup', '23 * * * *',
  $$delete from private.rate_limits
    where updated_at < now() - interval '1 day'
      and (locked_until is null or locked_until < now())$$);

-- ---------------------------------------------------------------------------
-- Code generators
-- ---------------------------------------------------------------------------
-- Crockford base32 with check symbol (mod 37).
create function private.crockford_check_char(p_body text) returns text
language plpgsql immutable set search_path = '' as $$
declare
  alphabet constant text := '0123456789ABCDEFGHJKMNPQRSTVWXYZ*~$=U';
  total numeric := 0;
  ch text;
begin
  foreach ch in array regexp_split_to_array(p_body, '') loop
    total := total * 32 + (strpos(alphabet, ch) - 1);
  end loop;
  return substr(alphabet, (mod(total, 37))::int + 1, 1);
end $$;
revoke all on function private.crockford_check_char(text) from public;

create function private.random_crockford(p_len integer) returns text
language plpgsql volatile set search_path = '' as $$
declare
  alphabet constant text := '0123456789ABCDEFGHJKMNPQRSTVWXYZ';
  bytes bytea := extensions.gen_random_bytes(p_len);
  result text := '';
begin
  for i in 0..p_len - 1 loop
    result := result || substr(alphabet, (get_byte(bytes, i) % 32) + 1, 1);
  end loop;
  return result;
end $$;
revoke all on function private.random_crockford(integer) from public;

create function private.new_teacher_code() returns text
language plpgsql volatile set search_path = '' as $$
declare body text;
begin
  loop
    body := private.random_crockford(9);
    exit when not exists (select 1 from public.teachers t where left(t.teacher_code, 9) = body);
  end loop;
  return body || private.crockford_check_char(body);
end $$;
revoke all on function private.new_teacher_code() from public;

-- Normalizes user input of a Teacher ID: uppercase, strips separators, maps I/L→1, O→0.
create function private.normalize_teacher_code(p_input text) returns text
language sql immutable set search_path = '' as $$
  select translate(upper(regexp_replace(coalesce(p_input, ''), '[\s-]', '', 'g')), 'ILO', '110')
$$;
revoke all on function private.normalize_teacher_code(text) from public;

-- ---------------------------------------------------------------------------
-- Rate limiting (exponential lockout). Bucket keys are hashed by the caller.
-- ---------------------------------------------------------------------------
create function private.rate_limit_hit(
  p_bucket text, p_max integer, p_window interval, p_base_lock interval
) returns table (allowed boolean, retry_after_seconds integer)
language plpgsql security definer set search_path = '' as $$
declare r private.rate_limits%rowtype;
begin
  insert into private.rate_limits as rl (bucket) values (p_bucket)
  on conflict (bucket) do nothing;
  select * into r from private.rate_limits where bucket = p_bucket for update;

  if r.locked_until is not null and r.locked_until > now() then
    return query select false, ceil(extract(epoch from r.locked_until - now()))::int;
    return;
  end if;

  if r.window_started_at < now() - p_window then
    r.window_started_at := now();
    r.hits := 0;
  end if;
  r.hits := r.hits + 1;

  if r.hits > p_max then
    r.locked_until := now() + least(p_base_lock * power(2, r.lock_count), interval '24 hours');
    r.lock_count := r.lock_count + 1;
    r.hits := 0;
    r.window_started_at := now();
  end if;

  update private.rate_limits
     set window_started_at = r.window_started_at, hits = r.hits, lock_count = r.lock_count,
         locked_until = r.locked_until, updated_at = now()
   where bucket = p_bucket;

  if r.locked_until is not null and r.locked_until > now() then
    return query select false, ceil(extract(epoch from r.locked_until - now()))::int;
  else
    return query select true, 0;
  end if;
end $$;
revoke all on function private.rate_limit_hit(text, integer, interval, interval) from public;

-- ---------------------------------------------------------------------------
-- Custom Access Token Hook: adds app_role, center_id, must_change_password.
-- Claims are hints for client routing; RLS always re-checks in the database.
-- ---------------------------------------------------------------------------
create function private.custom_access_token_hook(event jsonb) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  uid uuid := (event ->> 'user_id')::uuid;
  acc public.accounts%rowtype;
  center uuid;
  claims jsonb := coalesce(event -> 'claims', '{}'::jsonb);
begin
  select * into acc from public.accounts where user_id = uid;
  if acc.user_id is null then
    return jsonb_build_object('claims', claims);
  end if;
  if acc.kind in ('center_owner', 'center_staff') then
    select m.center_id into center from public.center_members m
    where m.user_id = uid and m.deleted_at is null and m.role in ('center_owner', 'center_staff');
  elsif acc.kind = 'student' then
    select s.center_id into center from public.students s
    where s.user_id = uid and s.deleted_at is null;
  end if;
  claims := claims
    || jsonb_build_object('app_role', acc.kind, 'must_change_password', acc.must_change_password)
    || case when center is not null then jsonb_build_object('center_id', center) else '{}'::jsonb end;
  return jsonb_build_object('claims', claims);
end $$;
revoke all on function private.custom_access_token_hook(jsonb) from public, anon, authenticated;
grant usage on schema private to supabase_auth_admin;
grant execute on function private.custom_access_token_hook(jsonb) to supabase_auth_admin;

-- ---------------------------------------------------------------------------
-- Grants (column-level where clients may write) and policies
-- ---------------------------------------------------------------------------
grant select on public.centers to authenticated;
grant update (name, require_activation_code, teachers_can_record_attendance) on public.centers to authenticated;

create policy centers_select on public.centers for select to authenticated using (
  (select private.is_platform_admin())
  or id in (select private.my_member_center_ids())
  or id = (select private.my_student_center_id())
);
create policy centers_update_owner on public.centers for update to authenticated
  using (id in (select private.my_owned_center_ids()))
  with check (id in (select private.my_owned_center_ids()));

grant select (user_id, kind, username, display_name, must_change_password, disabled_at, created_at)
  on public.accounts to authenticated;
create policy accounts_select on public.accounts for select to authenticated using (
  user_id = (select auth.uid())
  or (select private.is_platform_admin())
  or user_id in (select private.my_center_member_user_ids())
);

grant select on public.center_members to authenticated;
create policy center_members_select on public.center_members for select to authenticated using (
  user_id = (select auth.uid())
  or center_id in (select private.my_owned_center_ids())
  or (select private.is_platform_admin())
);

grant select, insert, delete on public.staff_permissions to authenticated;
create policy staff_permissions_select on public.staff_permissions for select to authenticated using (
  user_id = (select auth.uid())
  or center_id in (select private.my_owned_center_ids())
);
-- Only the owner grants permissions, and only to staff of the same center.
create policy staff_permissions_insert_owner on public.staff_permissions for insert to authenticated
with check (
  center_id in (select private.my_owned_center_ids())
  and exists (
    select 1 from public.center_members m
    where m.center_id = staff_permissions.center_id and m.user_id = staff_permissions.user_id
      and m.role = 'center_staff' and m.deleted_at is null)
);
create policy staff_permissions_delete_owner on public.staff_permissions for delete to authenticated
using (center_id in (select private.my_owned_center_ids()));

grant select on public.teachers to authenticated;
create policy teachers_select on public.teachers for select to authenticated using (
  user_id = (select auth.uid())
  or (select private.is_platform_admin())
  or user_id in (select private.my_center_member_user_ids())
);

grant select on public.students to authenticated;
grant update (full_name, grade, phone) on public.students to authenticated;
create policy students_select on public.students for select to authenticated using (
  user_id = (select auth.uid())
  or center_id in (select private.my_owned_center_ids())
  or (deleted_at is null and center_id in (select private.centers_with_permission('students.read')))
);
create policy students_update on public.students for update to authenticated
  using (deleted_at is null and center_id in (select private.centers_with_permission('students.write')))
  with check (center_id in (select private.centers_with_permission('students.write')));

grant select on public.feature_flags to authenticated;
grant insert (center_id, key, enabled), update (enabled) on public.feature_flags to authenticated;
create policy feature_flags_select on public.feature_flags for select to authenticated using (
  center_id is null
  or center_id in (select private.my_member_center_ids())
  or center_id = (select private.my_student_center_id())
  or (select private.is_platform_admin())
);
create policy feature_flags_insert_admin on public.feature_flags for insert to authenticated
  with check ((select private.is_platform_admin()));
create policy feature_flags_update_admin on public.feature_flags for update to authenticated
  using ((select private.is_platform_admin())) with check ((select private.is_platform_admin()));

grant select on public.audit_log to authenticated;
create policy audit_log_select on public.audit_log for select to authenticated using (
  (select private.is_platform_admin())
  or center_id in (select private.my_owned_center_ids())
);

-- Global add-on flags start OFF (CLAUDE.md §12, §13).
insert into public.feature_flags (center_id, key, enabled) values
  (null, 'whatsapp', false),
  (null, 'ai_calls', false);
