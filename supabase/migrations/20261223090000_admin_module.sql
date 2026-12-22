-- Admin module (roadmap step 7). Every function re-checks the platform admin
-- with TOTP (AAL2). Owner decision A39: the platform owner may read all data of
-- every center. He gets it through these read-only RPCs, not through wider RLS
-- policies, so each look at student data leaves an audit row.

create function private.require_platform_admin() returns void
language plpgsql stable security definer set search_path = '' as $$
begin
  if private.is_platform_admin() is not true then
    raise exception 'forbidden' using errcode = 'PT403';
  end if;
end $$;
revoke all on function private.require_platform_admin() from public;

-- Names typed by the admin are search text, not LIKE patterns.
create function private.like_contains(p_text text) returns text
language sql immutable set search_path = '' as $$
  select '%' || replace(replace(replace(btrim(p_text), '\', '\\'), '%', '\%'), '_', '\_') || '%'
$$;
revoke all on function private.like_contains(text) from public;

-- Audit viewer: newest first over all centers, and the security events alone.
create index audit_log_recent_idx on public.audit_log (created_at desc, id desc);
create index audit_log_security_idx on public.audit_log (created_at desc, id desc)
  where action in ('auth.lockout', 'auth.activation_lockout', 'account.password_reset',
                   'account.disable', 'account.enable');

-- ---------------------------------------------------------------------------
-- Centers
-- ---------------------------------------------------------------------------
-- Suspending locks out the owner, staff and students at once: sign-in is
-- refused, RLS returns nothing, and open sessions end. Teachers keep their
-- other centers. Nothing is deleted.
create or replace function public.admin_set_center_status(p_center_id uuid, p_status public.center_status)
returns void
language plpgsql volatile security definer set search_path = '' as $$
begin
  perform private.require_platform_admin();
  update public.centers set status = p_status where id = p_center_id and status <> p_status;
  if not found then
    if not exists (select 1 from public.centers where id = p_center_id) then
      raise exception 'not found' using errcode = 'PT404';
    end if;
    return;
  end if;
  if p_status = 'suspended' then
    delete from auth.sessions s where s.user_id in (
      select m.user_id from public.center_members m
      where m.center_id = p_center_id and m.role in ('center_owner', 'center_staff')
      union all
      select st.user_id from public.students st
      where st.center_id = p_center_id and st.user_id is not null);
  end if;
end $$;

-- my_student_id() is empty in a suspended center or for a disabled account;
-- user_id = auth.uid() let such a student read his row until the token expired.
alter policy students_select on public.students using (
  id = (select private.my_student_id())
  or center_id in (select private.my_owned_center_ids())
  or (deleted_at is null and center_id in (select private.centers_with_permission('students.read')))
);

create function public.admin_rename_center(p_center_id uuid, p_name text) returns void
language plpgsql volatile security definer set search_path = '' as $$
begin
  perform private.require_platform_admin();
  if p_name is null or char_length(btrim(p_name)) not between 2 and 120 then
    raise exception 'invalid name' using errcode = 'PT422';
  end if;
  update public.centers set name = btrim(p_name) where id = p_center_id;
  if not found then raise exception 'not found' using errcode = 'PT404'; end if;
end $$;

create function public.admin_centers(
  p_search text default null, p_status public.center_status default null,
  p_after_name text default null, p_after_id uuid default null, p_limit integer default 30
) returns table (id uuid, code text, name text, status public.center_status, students_count bigint, created_at timestamptz)
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_column
begin
  perform private.require_platform_admin();
  return query
    select c.id, c.code, c.name, c.status,
           (select count(*) from public.students s where s.center_id = c.id and s.deleted_at is null),
           c.created_at
    from public.centers c
    where (p_status is null or c.status = p_status)
      and (nullif(btrim(p_search), '') is null or c.name ilike private.like_contains(p_search)
           or c.code = lower(btrim(p_search)))
      and (p_after_id is null or (c.name, c.id) > (p_after_name, p_after_id))
    order by c.name, c.id
    limit least(greatest(coalesce(p_limit, 30), 1), 100);
end $$;

-- One center with its people, counts and plan.
create function public.admin_center(p_center_id uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare c public.centers%rowtype; v_today date; v_month date;
begin
  perform private.require_platform_admin();
  select * into c from public.centers where id = p_center_id;
  if c.id is null then raise exception 'not found' using errcode = 'PT404'; end if;
  v_today := (now() at time zone c.timezone)::date;
  v_month := date_trunc('month', v_today)::date;
  return jsonb_build_object(
    'id', c.id, 'code', c.code, 'name', c.name, 'status', c.status,
    'timezone', c.timezone, 'created_at', c.created_at,
    'members', (
      select coalesce(jsonb_agg(jsonb_build_object(
        'user_id', a.user_id, 'role', m.role, 'username', a.username, 'name', a.display_name,
        'disabled', a.disabled_at is not null) order by m.role, a.display_name), '[]')
      from public.center_members m join public.accounts a on a.user_id = m.user_id
      where m.center_id = c.id and m.deleted_at is null),
    'students', (select count(*) from public.students s where s.center_id = c.id and s.deleted_at is null),
    'active_subscriptions', (
      select count(*) from public.subscriptions s
      where s.center_id = c.id and s.cancelled_at is null and s.ends_on >= v_today and s.starts_on <= v_today),
    'collected_this_month', (
      select coalesce(sum(p.amount_piasters), 0) from public.payments p
      where p.center_id = c.id and p.business_date >= v_month and p.business_date <= v_today),
    'plan', (
      select jsonb_build_object('plan_id', cp.plan_id, 'name', pl.name, 'discount_bp', cp.discount_bp)
      from public.center_plans cp join public.platform_plans pl on pl.id = cp.plan_id
      where cp.center_id = c.id order by cp.id desc limit 1));
end $$;

-- ---------------------------------------------------------------------------
-- Students of a center (A39)
-- ---------------------------------------------------------------------------
create function public.admin_students(
  p_center_id uuid, p_search text default null, p_after_number bigint default null, p_limit integer default 50
) returns table (id uuid, student_number bigint, full_name text, grade text, phone text, activated boolean, disabled boolean)
language plpgsql volatile security definer set search_path = '' as $$
#variable_conflict use_column
declare v_search text := nullif(btrim(p_search), '');
begin
  perform private.require_platform_admin();
  if not exists (select 1 from public.centers c where c.id = p_center_id) then
    raise exception 'not found' using errcode = 'PT404';
  end if;
  if p_after_number is null then
    perform private.write_audit(p_center_id, 'admin.students_list', 'center', p_center_id::text);
  end if;
  return query
    select s.id, s.student_number, s.full_name, s.grade, s.phone, s.user_id is not null, a.disabled_at is not null
    from public.students s left join public.accounts a on a.user_id = s.user_id
    where s.center_id = p_center_id and s.deleted_at is null
      and (p_after_number is null or s.student_number > p_after_number)
      and (v_search is null or s.full_name ilike private.like_contains(v_search)
           or (v_search ~ '^[0-9]+$' and (s.student_number::text like v_search || '%' or s.phone like '%' || v_search || '%')))
    order by s.student_number
    limit least(greatest(coalesce(p_limit, 50), 1), 100);
end $$;

create function public.admin_student(p_student_id uuid) returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
declare st public.students%rowtype;
begin
  perform private.require_platform_admin();
  select * into st from public.students where id = p_student_id;
  if st.id is null then raise exception 'not found' using errcode = 'PT404'; end if;
  perform private.write_audit(st.center_id, 'admin.student_view', 'student', st.id::text);
  return jsonb_build_object(
    'id', st.id, 'center_id', st.center_id, 'student_number', st.student_number,
    'full_name', st.full_name, 'grade', st.grade, 'phone', st.phone, 'created_at', st.created_at,
    'user_id', st.user_id,
    'disabled', exists (select 1 from public.accounts a where a.user_id = st.user_id and a.disabled_at is not null),
    'guardians', (
      select coalesce(jsonb_agg(jsonb_build_object(
        'name', g.full_name, 'phone', g.phone, 'relation', g.relation) order by g.is_primary desc, g.created_at), '[]')
      from public.guardian_contacts g
      where g.center_id = st.center_id and g.student_id = st.id and g.deleted_at is null),
    'subjects', (
      select coalesce(jsonb_agg(jsonb_build_object(
        'name', sb.name, 'teacher', t.full_name) order by sb.name), '[]')
      from public.enrollments e join public.subjects sb on sb.center_id = e.center_id and sb.id = e.subject_id
      left join public.teachers t on t.user_id = sb.teacher_user_id
      where e.center_id = st.center_id and e.student_id = st.id and e.ended_at is null),
    'due_piasters', (
      select coalesce(sum(s.price_piasters - s.paid_piasters), 0) from public.subscriptions s
      where s.center_id = st.center_id and s.student_id = st.id and s.cancelled_at is null),
    'payments', (
      select coalesce(jsonb_agg(to_jsonb(x) order by x.created_at desc), '[]') from (
        select p.receipt_number, p.kind, p.amount_piasters, p.business_date, p.created_at
        from public.payments p
        where p.center_id = st.center_id and p.student_id = st.id order by p.created_at desc limit 20) x),
    'attendance', (
      select coalesce(jsonb_agg(to_jsonb(x) order by x.business_date desc), '[]') from (
        select at.business_date, at.status, sb.name as subject
        from public.attendance at join public.subjects sb on sb.center_id = at.center_id and sb.id = at.subject_id
        where at.center_id = st.center_id and at.student_id = st.id order by at.business_date desc limit 20) x),
    'exams', (
      select coalesce(jsonb_agg(to_jsonb(x) order by x.held_on desc), '[]') from (
        select e.title, e.held_on, r.score, e.max_score
        from public.exam_results r join public.exams e on e.center_id = r.center_id and e.id = r.exam_id
        where r.center_id = st.center_id and r.student_id = st.id and e.deleted_at is null
        order by e.held_on desc limit 20) x));
end $$;

-- ---------------------------------------------------------------------------
-- Teachers directory
-- ---------------------------------------------------------------------------
create function public.admin_teachers(
  p_search text default null, p_after_name text default null, p_after_id uuid default null, p_limit integer default 30
) returns table (user_id uuid, teacher_code text, full_name text, phone text, username text, disabled boolean, centers text[])
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_column
declare v_search text := nullif(btrim(p_search), '');
begin
  perform private.require_platform_admin();
  return query
    select t.user_id, t.teacher_code, t.full_name, t.phone, a.username, a.disabled_at is not null,
           array(select c.name from public.center_members m join public.centers c on c.id = m.center_id
                 where m.user_id = t.user_id and m.deleted_at is null order by c.name)
    from public.teachers t join public.accounts a on a.user_id = t.user_id
    where (v_search is null or t.full_name ilike private.like_contains(v_search)
           or t.teacher_code = upper(v_search) or a.username = lower(v_search)
           or t.phone like private.like_contains(v_search))
      and (p_after_id is null or (t.full_name, t.user_id) > (p_after_name, p_after_id))
    order by t.full_name, t.user_id
    limit least(greatest(coalesce(p_limit, 30), 1), 100);
end $$;

-- ---------------------------------------------------------------------------
-- Plans and prices. A change counts from the next month (owner decision A40):
-- the month close (step 18) asks the two functions below which terms were in
-- force on the first day of the month. The first ones ever set count at once.
-- ---------------------------------------------------------------------------
create function private.billing_plan_version(p_plan_id uuid, p_month date) returns uuid
language sql stable security definer set search_path = '' as $$
  select v.id from public.platform_plan_versions v where v.plan_id = p_plan_id
  order by (v.valid_from < (p_month::timestamp at time zone 'Africa/Cairo')) desc,
           case when v.valid_from < (p_month::timestamp at time zone 'Africa/Cairo') then v.valid_from end desc,
           v.valid_from
  limit 1
$$;
revoke all on function private.billing_plan_version(uuid, date) from public;

create function private.billing_center_plan(p_center_id uuid, p_month date)
returns table (plan_id uuid, discount_bp integer)
language sql stable security definer set search_path = '' as $$
  select cp.plan_id, cp.discount_bp from public.center_plans cp where cp.center_id = p_center_id
  order by (cp.created_at < (p_month::timestamp at time zone 'Africa/Cairo')) desc,
           case when cp.created_at < (p_month::timestamp at time zone 'Africa/Cairo') then cp.id end desc,
           cp.id
  limit 1
$$;
revoke all on function private.billing_center_plan(uuid, date) from public;

create function public.admin_plans() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  perform private.require_platform_admin();
  return (
    select coalesce(jsonb_agg(jsonb_build_object(
      'id', p.id, 'name', p.name,
      'whatsapp_piasters', v.whatsapp_piasters, 'ai_call_piasters', v.ai_call_piasters,
      'tiers', (select jsonb_agg(jsonb_build_object('above', t.above, 'unit_piasters', t.unit_piasters) order by t.above)
                from public.platform_plan_tiers t where t.plan_version_id = v.id),
      'centers', (
        select count(*) from public.centers c
        where (select cp.plan_id from public.center_plans cp where cp.center_id = c.id order by cp.id desc limit 1) = p.id)
      ) order by p.name), '[]')
    from public.platform_plans p
    join public.platform_plan_versions v on v.plan_id = p.id and v.valid_to is null
    where p.archived_at is null);
end $$;

-- p_tiers: [{"above":0,"unit_piasters":1000},{"above":1000,"unit_piasters":800}]
create function public.admin_save_plan(
  p_name text, p_tiers jsonb, p_whatsapp_piasters bigint default 0, p_ai_call_piasters bigint default 0,
  p_plan_id uuid default null
) returns uuid
language plpgsql volatile security definer set search_path = '' as $$
declare v_plan uuid := p_plan_id; v_version uuid; n integer;
begin
  perform private.require_platform_admin();
  if p_name is null or char_length(btrim(p_name)) not between 2 and 60
     or p_whatsapp_piasters is null or p_whatsapp_piasters not between 0 and 10000000
     or p_ai_call_piasters is null or p_ai_call_piasters not between 0 and 10000000
     or p_tiers is null or jsonb_typeof(p_tiers) <> 'array' or jsonb_array_length(p_tiers) not between 1 and 10 then
    raise exception 'invalid plan' using errcode = 'PT422';
  end if;
  if exists (
       select 1 from jsonb_array_elements(p_tiers) t
       where (coalesce(t ->> 'above', '') ~ '^[0-9]{1,8}$' and coalesce(t ->> 'unit_piasters', '') ~ '^[0-9]{1,8}$') is not true)
  then
    raise exception 'invalid tiers' using errcode = 'PT422';
  end if;
  select count(distinct (t ->> 'above')::integer) into n from jsonb_array_elements(p_tiers) t;
  if n <> jsonb_array_length(p_tiers)
     or not exists (select 1 from jsonb_array_elements(p_tiers) t where (t ->> 'above')::integer = 0)
     or exists (select 1 from jsonb_array_elements(p_tiers) t where (t ->> 'unit_piasters')::bigint > 10000000) then
    raise exception 'invalid tiers' using errcode = 'PT422';
  end if;
  if exists (select 1 from public.platform_plans p
             where p.name = btrim(p_name) and p.id is distinct from p_plan_id) then
    raise exception 'name taken' using errcode = 'PT409';
  end if;

  if v_plan is null then
    insert into public.platform_plans (name, created_by)
    values (btrim(p_name), (select auth.uid())) returning id into v_plan;
  else
    update public.platform_plans set name = btrim(p_name) where id = v_plan and archived_at is null;
    if not found then raise exception 'not found' using errcode = 'PT404'; end if;
    update public.platform_plan_versions set valid_to = now() where plan_id = v_plan and valid_to is null;
  end if;
  insert into public.platform_plan_versions (plan_id, whatsapp_piasters, ai_call_piasters, created_by)
  values (v_plan, p_whatsapp_piasters, p_ai_call_piasters, (select auth.uid())) returning id into v_version;
  insert into public.platform_plan_tiers (plan_version_id, above, unit_piasters)
  select v_version, (t ->> 'above')::integer, (t ->> 'unit_piasters')::bigint from jsonb_array_elements(p_tiers) t;
  perform private.write_audit(null, 'platform_plan.save', 'platform_plan', v_plan::text,
    jsonb_build_object('version_id', v_version, 'tiers', p_tiers));
  return v_plan;
end $$;

create function public.admin_archive_plan(p_plan_id uuid) returns void
language plpgsql volatile security definer set search_path = '' as $$
begin
  perform private.require_platform_admin();
  if exists (select 1 from public.centers c
             where (select cp.plan_id from public.center_plans cp where cp.center_id = c.id order by cp.id desc limit 1) = p_plan_id) then
    raise exception 'plan in use' using errcode = 'PT409';
  end if;
  update public.platform_plans set archived_at = now() where id = p_plan_id and archived_at is null;
  if not found then raise exception 'not found' using errcode = 'PT404'; end if;
  perform private.write_audit(null, 'platform_plan.archive', 'platform_plan', p_plan_id::text);
end $$;

create function public.admin_set_center_plan(p_center_id uuid, p_plan_id uuid, p_discount_bp integer default 0)
returns void
language plpgsql volatile security definer set search_path = '' as $$
begin
  perform private.require_platform_admin();
  if p_discount_bp is null or p_discount_bp not between 0 and 10000 then
    raise exception 'invalid discount' using errcode = 'PT422';
  end if;
  if not exists (select 1 from public.centers where id = p_center_id)
     or not exists (select 1 from public.platform_plans where id = p_plan_id and archived_at is null) then
    raise exception 'not found' using errcode = 'PT404';
  end if;
  insert into public.center_plans (center_id, plan_id, discount_bp, created_by)
  values (p_center_id, p_plan_id, p_discount_bp, (select auth.uid()));
  perform private.write_audit(p_center_id, 'center.plan_set', 'center', p_center_id::text,
    jsonb_build_object('plan_id', p_plan_id, 'discount_bp', p_discount_bp));
end $$;

-- ---------------------------------------------------------------------------
-- Dashboard and audit viewer
-- ---------------------------------------------------------------------------
create function public.admin_dashboard() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare v_today date := (now() at time zone 'Africa/Cairo')::date;
        v_month timestamptz := date_trunc('month', now() at time zone 'Africa/Cairo') at time zone 'Africa/Cairo';
        v_last timestamptz := (date_trunc('month', now() at time zone 'Africa/Cairo') - interval '1 month') at time zone 'Africa/Cairo';
begin
  perform private.require_platform_admin();
  return (
    select jsonb_build_object(
      'active_centers', count(*) filter (where c.status = 'active'),
      'suspended_centers', count(*) filter (where c.status = 'suspended'),
      'students', coalesce(sum(st.total), 0),
      'new_students', coalesce(sum(st.this_month), 0),
      'new_students_last_month', coalesce(sum(st.last_month), 0),
      'active_subscriptions', coalesce(sum(su.live), 0),
      'teachers', (select count(*) from public.teachers))
    from public.centers c
    cross join lateral (
      select count(*) as total,
             count(*) filter (where s.created_at >= v_month) as this_month,
             count(*) filter (where s.created_at >= v_last and s.created_at < v_month) as last_month
      from public.students s where s.center_id = c.id and s.deleted_at is null) st
    cross join lateral (
      select count(*) as live from public.subscriptions s
      where s.center_id = c.id and s.cancelled_at is null and s.ends_on >= v_today and s.starts_on <= v_today) su);
end $$;

create function public.admin_audit(
  p_center_id uuid default null, p_security boolean default false,
  p_before timestamptz default null, p_before_id bigint default null, p_limit integer default 50
) returns table (id bigint, created_at timestamptz, center_name text, actor_name text, actor_role public.app_role,
                 action text, entity text, entity_id text)
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_column
declare n integer := least(greatest(coalesce(p_limit, 50), 1), 100);
        t timestamptz := coalesce(p_before, 'infinity'); i bigint := coalesce(p_before_id, 9223372036854775807);
begin
  perform private.require_platform_admin();
  -- Three plain queries instead of one with optional filters: each has its index.
  return query
    with page as (
      (select l.* from public.audit_log l
       where p_center_id is null and not coalesce(p_security, false)
         and l.created_at <= t and (l.created_at, l.id) < (t, i)
       order by l.created_at desc, l.id desc limit n)
      union all
      (select l.* from public.audit_log l
       where p_security and l.action in ('auth.lockout', 'auth.activation_lockout', 'account.password_reset',
                                         'account.disable', 'account.enable')
         and (p_center_id is null or l.center_id = p_center_id)
         and l.created_at <= t and (l.created_at, l.id) < (t, i)
       order by l.created_at desc, l.id desc limit n)
      union all
      (select l.* from public.audit_log l
       where l.center_id = p_center_id and not coalesce(p_security, false)
         and l.created_at <= t and (l.created_at, l.id) < (t, i)
       order by l.created_at desc, l.id desc limit n))
    select l.id, l.created_at, c.name, a.display_name, l.actor_role, l.action, l.entity, l.entity_id
    from page l
    left join public.centers c on c.id = l.center_id
    left join public.accounts a on a.user_id = l.actor_id
    order by l.created_at desc, l.id desc;
end $$;

do $$
declare f regprocedure;
begin
  for f in select p.oid::regprocedure from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           where n.nspname = 'public' and p.proname in (
             'admin_rename_center', 'admin_centers', 'admin_center', 'admin_students', 'admin_student',
             'admin_teachers', 'admin_plans', 'admin_save_plan', 'admin_archive_plan',
             'admin_set_center_plan', 'admin_dashboard', 'admin_audit') loop
    execute format('revoke all on function %s from public, anon', f);
    execute format('grant execute on function %s to authenticated', f);
  end loop;
end $$;
