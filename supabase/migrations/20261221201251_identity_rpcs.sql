-- Phase 1: RPCs for identity flows.
-- * User RPCs (role authenticated): re-check authorization inside, validate input.
-- * Service RPCs (role service_role only, prefix svc_): called by Edge Functions
--   after they verified the caller's JWT/AAL; they re-check what the database can.
-- Errors raised with SQLSTATE 'PTxxx' map to HTTP xxx in PostgREST.

-- ---------------------------------------------------------------------------
-- Activation codes (A8, A13): 8 Crockford chars shown once as XXXX-XXXX,
-- stored as a bcrypt hash, single use, expire after 30 days.
-- ---------------------------------------------------------------------------
create function private.issue_activation_code(p_student_id uuid, p_center_id uuid)
returns table (code text, expires_at timestamptz)
language plpgsql security definer set search_path = '' as $$
declare
  raw text := private.random_crockford(8);
  exp timestamptz := now() + interval '30 days';
begin
  insert into private.student_activation_codes as c (student_id, center_id, code_hash, expires_at, created_by)
  values (p_student_id, p_center_id, extensions.crypt(raw, extensions.gen_salt('bf', 8)), exp, (select auth.uid()))
  on conflict (student_id) do update
    set code_hash = excluded.code_hash, expires_at = excluded.expires_at,
        used_at = null, created_by = excluded.created_by, created_at = now();
  return query select left(raw, 4) || '-' || right(raw, 4), exp;
end $$;
revoke all on function private.issue_activation_code(uuid, uuid) from public;

create function private.activation_code_valid(p_student_id uuid, p_code text) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from private.student_activation_codes c
    where c.student_id = p_student_id and c.used_at is null and c.expires_at > now()
      and c.code_hash = extensions.crypt(
            translate(upper(regexp_replace(coalesce(p_code, ''), '[\s-]', '', 'g')), 'ILO', '110'),
            c.code_hash))
$$;
revoke all on function private.activation_code_valid(uuid, text) from public;

-- Exactly one center where the caller holds the permission (owner/staff belong to one center).
create function private.single_center_with_permission(p public.staff_permission) returns uuid
language plpgsql stable security definer set search_path = '' as $$
declare ids uuid[];
begin
  select array_agg(c) into ids from private.centers_with_permission(p) c;
  if ids is null or cardinality(ids) <> 1 then
    raise exception 'forbidden' using errcode = 'PT403';
  end if;
  return ids[1];
end $$;
revoke all on function private.single_center_with_permission(public.staff_permission) from public;

-- ---------------------------------------------------------------------------
-- User RPCs
-- ---------------------------------------------------------------------------

-- Registers a student in the caller's center (owner or staff with students.write).
-- Returns the activation code ONCE; it is never retrievable again.
create function public.register_student(
  p_full_name text, p_grade text default null, p_phone text default null,
  p_student_number bigint default null
) returns table (student_id uuid, student_number bigint, activation_code text, activation_expires_at timestamptz)
language plpgsql volatile security definer set search_path = '' as $$
declare
  v_center uuid := private.single_center_with_permission('students.write');
  v_number bigint := p_student_number;
  v_id uuid;
  v_code text;
  v_exp timestamptz;
begin
  if p_full_name is null or char_length(btrim(p_full_name)) not between 2 and 120 then
    raise exception 'invalid full_name' using errcode = 'PT422';
  end if;
  if p_phone is not null and p_phone !~ '^\+?[0-9]{8,15}$' then
    raise exception 'invalid phone' using errcode = 'PT422';
  end if;
  if p_grade is not null and char_length(p_grade) > 60 then
    raise exception 'invalid grade' using errcode = 'PT422';
  end if;

  if v_number is null then
    -- Gapless-enough auto numbering from a locked per-center counter; skips custom numbers.
    insert into private.counters (center_id, name, value) values (v_center, 'student_number', 0)
    on conflict do nothing;
    loop
      update private.counters set value = value + 1
       where center_id = v_center and name = 'student_number'
      returning value into v_number;
      exit when not exists (
        select 1 from public.students s where s.center_id = v_center and s.student_number = v_number);
    end loop;
  elsif v_number not between 1 and 999999999 then
    raise exception 'invalid student_number' using errcode = 'PT422';
  elsif exists (select 1 from public.students s where s.center_id = v_center and s.student_number = v_number) then
    raise exception 'student_number taken' using errcode = 'PT409';
  end if;

  insert into public.students (center_id, student_number, full_name, grade, phone, created_by, updated_by)
  values (v_center, v_number, btrim(p_full_name), nullif(btrim(p_grade), ''), p_phone,
          (select auth.uid()), (select auth.uid()))
  returning id into v_id;

  select c.code, c.expires_at into v_code, v_exp from private.issue_activation_code(v_id, v_center) c;
  perform private.write_audit(v_center, 'student.register', 'student', v_id::text,
    jsonb_build_object('student_number', v_number));
  return query select v_id, v_number, v_code, v_exp;
end $$;
revoke all on function public.register_student(text, text, text, bigint) from public, anon;
grant execute on function public.register_student(text, text, text, bigint) to authenticated;

-- New activation code for a student who has not activated yet (old code stops working).
create function public.regenerate_activation_code(p_student_id uuid)
returns table (activation_code text, activation_expires_at timestamptz)
language plpgsql volatile security definer set search_path = '' as $$
declare v_center uuid := private.single_center_with_permission('students.write');
begin
  if not exists (select 1 from public.students s
                 where s.id = p_student_id and s.center_id = v_center
                   and s.deleted_at is null and s.user_id is null) then
    raise exception 'not found' using errcode = 'PT404';
  end if;
  perform private.write_audit(v_center, 'student.activation_code_reissue', 'student', p_student_id::text);
  return query select c.code, c.expires_at from private.issue_activation_code(p_student_id, v_center) c;
end $$;
revoke all on function public.regenerate_activation_code(uuid) from public, anon;
grant execute on function public.regenerate_activation_code(uuid) to authenticated;

-- Teacher ID lookup for invitations: returns ONLY the display name.
-- Owner or staff with teachers.invite; 20 lookups per hour per user.
create function public.lookup_teacher_by_code(p_code text) returns text
language plpgsql volatile security definer set search_path = '' as $$
declare
  v_center uuid := private.single_center_with_permission('teachers.invite');
  v_ok boolean;
  v_name text;
begin
  select allowed into v_ok from private.rate_limit_hit(
    'teacher_lookup:' || (select auth.uid())::text, 20, interval '1 hour', interval '1 hour');
  if not v_ok then
    raise exception 'rate limited' using errcode = 'PT429';
  end if;
  select t.full_name into v_name
  from public.teachers t join public.accounts a on a.user_id = t.user_id
  where t.teacher_code = private.normalize_teacher_code(p_code) and a.disabled_at is null;
  perform private.write_audit(v_center, 'teacher.lookup', 'teacher', null,
    jsonb_build_object('found', v_name is not null));
  return v_name;
end $$;
revoke all on function public.lookup_teacher_by_code(text) from public, anon;
grant execute on function public.lookup_teacher_by_code(text) to authenticated;

-- Admin (AAL2) suspends or re-activates a center. Audited by trigger.
create function public.admin_set_center_status(p_center_id uuid, p_status public.center_status)
returns void
language plpgsql volatile security definer set search_path = '' as $$
begin
  if not private.is_platform_admin() then
    raise exception 'forbidden' using errcode = 'PT403';
  end if;
  update public.centers set status = p_status where id = p_center_id;
  if not found then
    raise exception 'not found' using errcode = 'PT404';
  end if;
end $$;
revoke all on function public.admin_set_center_status(uuid, public.center_status) from public, anon;
grant execute on function public.admin_set_center_status(uuid, public.center_status) to authenticated;

-- Admin (AAL2) disables or re-enables any non-admin account (e.g. a teacher).
create function public.admin_set_account_disabled(p_user_id uuid, p_disabled boolean)
returns void
language plpgsql volatile security definer set search_path = '' as $$
begin
  if not private.is_platform_admin() then
    raise exception 'forbidden' using errcode = 'PT403';
  end if;
  update public.accounts
     set disabled_at = case when p_disabled then coalesce(disabled_at, now()) end
   where user_id = p_user_id and kind <> 'platform_admin';
  if not found then
    raise exception 'not found' using errcode = 'PT404';
  end if;
  -- Also block at the Auth layer: ban new sign-ins and end existing sessions.
  update auth.users set banned_until = case when p_disabled then 'infinity'::timestamptz end
   where id = p_user_id;
  if p_disabled then
    delete from auth.sessions where user_id = p_user_id;
  end if;
  perform private.write_audit(null, case when p_disabled then 'account.disable' else 'account.enable' end,
    'account', p_user_id::text);
end $$;
revoke all on function public.admin_set_account_disabled(uuid, boolean) from public, anon;
grant execute on function public.admin_set_account_disabled(uuid, boolean) to authenticated;

-- ---------------------------------------------------------------------------
-- Service RPCs (Edge Functions only)
-- ---------------------------------------------------------------------------
create function public.svc_rate_limit_hit(
  p_bucket text, p_max integer, p_window_seconds integer, p_lock_seconds integer
) returns table (allowed boolean, retry_after_seconds integer)
language sql volatile security definer set search_path = '' as $$
  select * from private.rate_limit_hit(p_bucket, p_max,
    make_interval(secs => p_window_seconds), make_interval(secs => p_lock_seconds))
$$;

create function public.svc_rate_limit_reset(p_bucket text) returns void
language sql volatile security definer set search_path = '' as $$
  update private.rate_limits set hits = 0, window_started_at = now(), updated_at = now()
  where bucket = p_bucket and (locked_until is null or locked_until < now())
$$;

-- Lockout state of a bucket without counting a hit.
create function public.svc_rate_limit_locked(p_bucket text) returns integer
language sql stable security definer set search_path = '' as $$
  select coalesce((select ceil(extract(epoch from locked_until - now()))::int
                   from private.rate_limits
                   where bucket = p_bucket and locked_until > now()), 0)
$$;

-- Login resolution for username logins. active = may sign in.
create function public.svc_resolve_username(p_username text)
returns table (user_id uuid, kind public.app_role, active boolean)
language sql stable security definer set search_path = '' as $$
  select a.user_id, a.kind,
         a.disabled_at is null
         and not exists (
           select 1 from public.center_members m join public.centers c on c.id = m.center_id
           where m.user_id = a.user_id and m.deleted_at is null
             and m.role in ('center_owner', 'center_staff') and c.status <> 'active')
         and (a.kind not in ('center_owner', 'center_staff') or exists (
           select 1 from public.center_members m
           where m.user_id = a.user_id and m.deleted_at is null
             and m.role in ('center_owner', 'center_staff')))
  from public.accounts a
  where a.username = lower(btrim(p_username)) and a.kind <> 'student'
$$;

create function public.svc_resolve_student(p_center_code text, p_student_number bigint)
returns table (student_id uuid, center_id uuid, user_id uuid, active boolean, require_activation_code boolean)
language sql stable security definer set search_path = '' as $$
  select s.id, s.center_id, s.user_id,
         c.status = 'active' and s.deleted_at is null
           and coalesce((select a.disabled_at is null from public.accounts a where a.user_id = s.user_id), true),
         c.require_activation_code
  from public.centers c
  join public.students s on s.center_id = c.id and s.student_number = p_student_number
  where c.code = lower(btrim(p_center_code))
$$;

-- Activation step 1: may this student activate with this code? Null for ANY failure.
create function public.svc_check_activation(p_center_code text, p_student_number bigint, p_code text)
returns uuid
language sql stable security definer set search_path = '' as $$
  select s.id
  from public.centers c
  join public.students s on s.center_id = c.id and s.student_number = p_student_number
  where c.code = lower(btrim(p_center_code)) and c.status = 'active'
    and s.deleted_at is null and s.user_id is null
    and (not c.require_activation_code or private.activation_code_valid(s.id, p_code))
$$;

-- Activation step 2 (after the auth user exists): link it, burn the code. Re-checks under lock.
create function public.svc_complete_activation(p_student_id uuid, p_user_id uuid, p_code text)
returns boolean
language plpgsql volatile security definer set search_path = '' as $$
declare s public.students%rowtype; v_required boolean;
begin
  select * into s from public.students where id = p_student_id for update;
  select c.require_activation_code into v_required
  from public.centers c where c.id = s.center_id and c.status = 'active';
  if s.id is null or v_required is null or s.deleted_at is not null or s.user_id is not null
     or (v_required and not private.activation_code_valid(s.id, p_code)) then
    return false;
  end if;
  insert into public.accounts (user_id, kind, display_name, created_by)
  values (p_user_id, 'student', s.full_name, p_user_id);
  update public.students set user_id = p_user_id where id = s.id;
  update private.student_activation_codes set used_at = now() where student_id = s.id;
  perform private.write_audit(s.center_id, 'student.activate', 'student', s.id::text, '{}'::jsonb, p_user_id);
  return true;
end $$;

create function public.svc_register_teacher(
  p_user_id uuid, p_username text, p_full_name text, p_phone text
) returns text
language plpgsql volatile security definer set search_path = '' as $$
declare v_code text := private.new_teacher_code();
begin
  insert into public.accounts (user_id, kind, username, display_name, created_by)
  values (p_user_id, 'teacher', lower(btrim(p_username)), btrim(p_full_name), p_user_id);
  insert into public.teachers (user_id, teacher_code, full_name, phone)
  values (p_user_id, v_code, btrim(p_full_name), p_phone);
  perform private.write_audit(null, 'teacher.signup', 'teacher', p_user_id::text, '{}'::jsonb, p_user_id);
  return v_code;
end $$;

-- Center + owner login, by a platform admin (the Edge Function verified AAL2).
create function public.svc_create_center(
  p_actor uuid, p_code text, p_name text,
  p_owner_user_id uuid, p_owner_username text, p_owner_display_name text
) returns table (center_id uuid, center_code text)
language plpgsql volatile security definer set search_path = '' as $$
declare v_code text := lower(btrim(p_code)); v_center uuid;
begin
  if not exists (select 1 from public.accounts a
                 where a.user_id = p_actor and a.kind = 'platform_admin' and a.disabled_at is null) then
    raise exception 'forbidden' using errcode = 'PT403';
  end if;
  if v_code is null or v_code = '' then
    loop
      v_code := lpad((floor(random() * 1000000))::int::text, 6, '0');
      exit when not exists (select 1 from public.centers c where c.code = v_code);
    end loop;
  elsif exists (select 1 from public.centers c where c.code = v_code) then
    raise exception 'center_code taken' using errcode = 'PT409';
  end if;

  insert into public.centers (code, name, created_by, updated_by)
  values (v_code, btrim(p_name), p_actor, p_actor) returning id into v_center;
  insert into public.accounts (user_id, kind, username, display_name, must_change_password, created_by)
  values (p_owner_user_id, 'center_owner', lower(btrim(p_owner_username)), btrim(p_owner_display_name), true, p_actor);
  insert into public.center_members (center_id, user_id, role, created_by)
  values (v_center, p_owner_user_id, 'center_owner', p_actor);
  perform private.write_audit(v_center, 'center.create', 'center', v_center::text,
    jsonb_build_object('code', v_code), p_actor);
  return query select v_center, v_code;
end $$;

-- Staff login by the center owner.
create function public.svc_create_staff(
  p_actor uuid, p_user_id uuid, p_username text, p_display_name text,
  p_permissions public.staff_permission[]
) returns uuid
language plpgsql volatile security definer set search_path = '' as $$
declare v_center uuid;
begin
  select m.center_id into v_center
  from public.center_members m
  join public.centers c on c.id = m.center_id and c.status = 'active'
  join public.accounts a on a.user_id = m.user_id and a.disabled_at is null
  where m.user_id = p_actor and m.role = 'center_owner' and m.deleted_at is null;
  if v_center is null then
    raise exception 'forbidden' using errcode = 'PT403';
  end if;
  insert into public.accounts (user_id, kind, username, display_name, must_change_password, created_by)
  values (p_user_id, 'center_staff', lower(btrim(p_username)), btrim(p_display_name), true, p_actor);
  insert into public.center_members (center_id, user_id, role, created_by)
  values (v_center, p_user_id, 'center_staff', p_actor);
  insert into public.staff_permissions (center_id, user_id, permission, granted_by)
  select v_center, p_user_id, p, p_actor from unnest(coalesce(p_permissions, '{}')) p
  on conflict do nothing;
  perform private.write_audit(v_center, 'staff.create', 'account', p_user_id::text,
    jsonb_build_object('permissions', to_jsonb(coalesce(p_permissions, '{}'))), p_actor);
  return v_center;
end $$;

-- Password reset authority (CLAUDE.md §6):
-- admin (AAL2) → any non-admin; owner → own staff and students; staff with
-- students.reset_password → own center's students.
create function public.svc_can_reset_password(p_actor uuid, p_actor_aal2 boolean, p_target uuid)
returns table (allowed boolean, center_id uuid)
language plpgsql stable security definer set search_path = '' as $$
declare
  actor public.accounts%rowtype;
  target public.accounts%rowtype;
  t_center uuid;
  a_center uuid;
  a_role public.member_role;
begin
  select * into actor from public.accounts where user_id = p_actor and disabled_at is null;
  select * into target from public.accounts where user_id = p_target;
  if actor.user_id is null or target.user_id is null or target.kind = 'platform_admin'
     or p_actor = p_target then
    return query select false, null::uuid; return;
  end if;

  if target.kind = 'student' then
    select s.center_id into t_center from public.students s where s.user_id = p_target;
  else
    select m.center_id into t_center from public.center_members m
    where m.user_id = p_target and m.deleted_at is null and m.role in ('center_owner', 'center_staff');
  end if;

  if actor.kind = 'platform_admin' then
    return query select p_actor_aal2, t_center; return;
  end if;

  select m.center_id, m.role into a_center, a_role
  from public.center_members m join public.centers c on c.id = m.center_id and c.status = 'active'
  where m.user_id = p_actor and m.deleted_at is null and m.role in ('center_owner', 'center_staff');
  if a_center is null or a_center is distinct from t_center then
    return query select false, null::uuid; return;
  end if;

  if a_role = 'center_owner' and target.kind in ('center_staff', 'student') then
    return query select true, t_center; return;
  end if;
  if a_role = 'center_staff' and target.kind = 'student' and exists (
       select 1 from public.staff_permissions sp
       where sp.center_id = a_center and sp.user_id = p_actor
         and sp.permission = 'students.reset_password') then
    return query select true, t_center; return;
  end if;
  return query select false, null::uuid;
end $$;

create function public.svc_set_must_change_password(p_user_id uuid, p_value boolean) returns void
language sql volatile security definer set search_path = '' as $$
  update public.accounts set must_change_password = p_value where user_id = p_user_id
$$;

create function public.svc_account_info(p_user_id uuid)
returns table (kind public.app_role, username text, display_name text, must_change_password boolean,
               disabled boolean, center_id uuid, student_number bigint, phone text)
language sql stable security definer set search_path = '' as $$
  select a.kind, a.username, a.display_name, a.must_change_password, a.disabled_at is not null,
         coalesce(
           (select m.center_id from public.center_members m
            where m.user_id = a.user_id and m.deleted_at is null and m.role in ('center_owner', 'center_staff')),
           (select s.center_id from public.students s where s.user_id = a.user_id)),
         (select s.student_number from public.students s where s.user_id = a.user_id),
         coalesce((select t.phone from public.teachers t where t.user_id = a.user_id),
                  (select s.phone from public.students s where s.user_id = a.user_id))
  from public.accounts a where a.user_id = p_user_id
$$;

create function public.svc_audit(
  p_center_id uuid, p_action text, p_entity text, p_entity_id text,
  p_summary jsonb, p_actor uuid
) returns void
language sql volatile security definer set search_path = '' as $$
  select private.write_audit(p_center_id, p_action, p_entity, p_entity_id, p_summary, p_actor)
$$;

-- Ends sessions of a user (refresh tokens die with their session). Optionally keeps one.
create function public.svc_revoke_sessions(p_user_id uuid, p_keep_session uuid default null) returns integer
language plpgsql volatile security definer set search_path = '' as $$
declare n integer;
begin
  delete from auth.sessions
   where user_id = p_user_id and (p_keep_session is null or id <> p_keep_session);
  get diagnostics n = row_count;
  return n;
end $$;

-- First platform admin only (bootstrap script). Refuses once an admin exists.
create function public.svc_bootstrap_admin(p_user_id uuid, p_username text, p_display_name text) returns void
language plpgsql volatile security definer set search_path = '' as $$
begin
  if exists (select 1 from public.accounts where kind = 'platform_admin') then
    raise exception 'admin already exists' using errcode = 'PT409';
  end if;
  insert into public.accounts (user_id, kind, username, display_name, created_by)
  values (p_user_id, 'platform_admin', lower(btrim(p_username)), btrim(p_display_name), p_user_id);
  perform private.write_audit(null, 'admin.bootstrap', 'account', p_user_id::text, '{}'::jsonb, p_user_id);
end $$;

-- Only the Edge Functions' service role may call svc_* functions.
do $$
declare f regprocedure;
begin
  for f in
    select p.oid::regprocedure from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname like 'svc\_%'
  loop
    execute format('revoke all on function %s from public, anon, authenticated', f);
    execute format('grant execute on function %s to service_role', f);
  end loop;
end $$;
