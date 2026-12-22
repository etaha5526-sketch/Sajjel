-- Dashboards (roadmap step 16, ADR-0035): one call per home screen.
--
-- * Past days come from rollups. Today and yesterday are counted live, so a
--   scan at the door never waits for a counter row.
-- * An older day that changes (late phone, correction) is marked and counted
--   again within five minutes.
-- * Money comes from cashbox_daily_stats, which is exact at every moment, so
--   the two money columns that were planned here are dropped.

alter table public.center_daily_stats drop column collected_piasters, drop column expenses_piasters;

create table public.subject_daily_stats (
  center_id uuid not null,
  business_date date not null,
  subject_id uuid not null,
  sessions_count integer not null default 0,
  present_count integer not null default 0,
  absent_count integer not null default 0,
  primary key (center_id, business_date, subject_id),
  foreign key (center_id, subject_id) references public.subjects (center_id, id)
);
create index subject_daily_stats_subject_idx on public.subject_daily_stats (center_id, subject_id, business_date);
alter table public.subject_daily_stats enable row level security;
alter table public.subject_daily_stats force row level security;
grant select on public.subject_daily_stats to authenticated;
create policy subject_daily_stats_select on public.subject_daily_stats for select to authenticated using (
  center_id in (select private.centers_with_permission('reports.view')) or subject_id in (select private.my_teaching_subject_ids())
);

create table private.stats_dirty (
  center_id uuid not null references public.centers (id),
  business_date date not null,
  marked_at timestamptz not null default clock_timestamp(),
  primary key (center_id, business_date)
);
alter table private.stats_dirty enable row level security;
alter table private.stats_dirty force row level security;

-- ---------------------------------------------------------------------------
-- Counting
-- ---------------------------------------------------------------------------
create function private.count_subject_days(p_center uuid, p_from date, p_to date)
returns table (business_date date, subject_id uuid, sessions integer, present integer, absent integer)
language sql stable security definer set search_path = '' as $$
  select s.business_date, s.subject_id, count(*)::integer, coalesce(sum(n.present), 0)::integer, coalesce(sum(n.absent), 0)::integer
  from public.class_sessions s
  left join lateral (
    select count(*) filter (where a.status = 'present') as present, count(*) filter (where a.status = 'absent') as absent
    from public.attendance a
    where a.center_id = s.center_id and a.session_id = s.id and a.business_date = s.business_date) n on true
  where s.center_id = p_center and s.business_date between p_from and p_to and s.status <> 'cancelled'
  group by 1, 2
$$;
revoke all on function private.count_subject_days(uuid, date, date) from public;

create function private.refresh_center_stats(p_center uuid, p_from date, p_to date) returns void
language plpgsql volatile security definer set search_path = '' as $$
declare v_zone text := (select c.timezone from public.centers c where c.id = p_center);
begin
  delete from public.subject_daily_stats d where d.center_id = p_center and d.business_date between p_from and p_to;
  insert into public.subject_daily_stats (center_id, business_date, subject_id, sessions_count, present_count, absent_count)
  select p_center, x.business_date, x.subject_id, x.sessions, x.present, x.absent from private.count_subject_days(p_center, p_from, p_to) x;
  insert into public.center_daily_stats (center_id, business_date, sessions_count, present_count, absent_count, new_students, new_subscriptions)
  select p_center, d.day, coalesce(x.s, 0), coalesce(x.p, 0), coalesce(x.a, 0),
    (select count(*) from public.students s where s.center_id = p_center and s.deleted_at is null and s.created_at >= d.starts and s.created_at < d.ends),
    (select count(*) from public.subscriptions u where u.center_id = p_center and u.kind <> 'per_session' and u.created_at >= d.starts and u.created_at < d.ends)
  from (select g::date as day, g::date::timestamp at time zone v_zone as starts, (g::date + 1)::timestamp at time zone v_zone as ends
        from generate_series(p_from, p_to, interval '1 day') g) d
  left join (select t.business_date, sum(t.sessions_count) as s, sum(t.present_count) as p, sum(t.absent_count) as a
             from public.subject_daily_stats t where t.center_id = p_center and t.business_date between p_from and p_to group by 1) x on x.business_date = d.day
  on conflict (center_id, business_date) do update
    set sessions_count = excluded.sessions_count, present_count = excluded.present_count, absent_count = excluded.absent_count,
        new_students = excluded.new_students, new_subscriptions = excluded.new_subscriptions, updated_at = now();
end $$;
revoke all on function private.refresh_center_stats(uuid, date, date) from public;

-- Today and yesterday are counted live, so only older days are marked.
create function private.mark_old_days() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  -- "do update" and not "do nothing": the row lock makes the job wait for us.
  insert into private.stats_dirty (center_id, business_date)
  select distinct n.center_id, n.business_date from new_rows n
  where n.business_date < (now() at time zone 'Africa/Cairo')::date - 1 order by 1, 2
  on conflict (center_id, business_date) do update set marked_at = clock_timestamp();
  return null;
end $$;
revoke all on function private.mark_old_days() from public;
create trigger attendance_mark_insert after insert on public.attendance
  referencing new table as new_rows for each statement execute function private.mark_old_days();
create trigger attendance_mark_update after update on public.attendance
  referencing new table as new_rows for each statement execute function private.mark_old_days();
create trigger class_sessions_mark_insert after insert on public.class_sessions
  referencing new table as new_rows for each statement execute function private.mark_old_days();
create trigger class_sessions_mark_update after update on public.class_sessions
  referencing new table as new_rows for each statement execute function private.mark_old_days();

-- Marked days, every five minutes.
create procedure private.refresh_dirty_stats() language plpgsql as $$
declare d record;
begin
  for i in 1..2000 loop
    delete from private.stats_dirty x where (x.center_id, x.business_date) = (
      select y.center_id, y.business_date from private.stats_dirty y order by y.marked_at limit 1 for update skip locked)
    returning * into d;
    exit when d.center_id is null;
    perform private.refresh_center_stats(d.center_id, d.business_date, d.business_date);
    commit;
  end loop;
end $$;
revoke all on procedure private.refresh_dirty_stats() from public;

-- Every night: the last days of every center. A failed night is caught up.
create procedure private.refresh_all_stats(p_days integer default 4) language plpgsql as $$
declare c record;
begin
  for c in select x.id, (now() at time zone x.timezone)::date as today from public.centers x order by x.id loop
    begin
      perform private.refresh_center_stats(c.id, c.today - p_days, c.today - 1);
    exception when others then
      insert into private.job_problems (job, center_id, detail) values ('center-stats', c.id, sqlstate || ' ' || sqlerrm);
    end;
    commit;
  end loop;
end $$;
revoke all on procedure private.refresh_all_stats(integer) from public;

select cron.schedule('center-stats', '37 23 * * *', 'call private.refresh_all_stats()');
select cron.schedule('center-stats-late', '*/5 * * * *', 'call private.refresh_dirty_stats()');

-- Centers that already have data.
do $$
declare c record;
begin
  for c in select s.center_id, min(s.business_date) as first from public.class_sessions s group by 1 loop
    perform private.refresh_center_stats(c.center_id, c.first, private.center_today(c.center_id) - 1);
  end loop;
end $$;

-- ---------------------------------------------------------------------------
-- Renewals: the same list for the screen, the dashboard and the reminders
-- ---------------------------------------------------------------------------
create function private.renewal_rows(p_center uuid, p_subject_id uuid default null, p_after_ends date default null, p_after_id uuid default null, p_limit integer default 100)
returns table (subscription_id uuid, student_id uuid, student_number bigint, full_name text, title text,
               kind public.subscription_kind, ends_on date, sessions_left integer, ended boolean)
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_today date := private.center_today(p_center);
  c public.centers%rowtype;
begin
  select * into c from public.centers where id = p_center;
  return query
    with live as materialized (
      select u.id, u.student_id, u.kind, u.subject_id, u.package_version_id, u.starts_on, u.ends_on, u.created_at, u.sessions_total - u.sessions_used as left_n
      from public.subscriptions u
      where u.center_id = p_center and u.cancelled_at is null and u.kind <> 'per_session' and u.ends_on >= v_today - 45
    ), covers as (
      select l.id, l.student_id, l.subject_id, l.ends_on, l.created_at, l.left_n from live l where l.subject_id is not null
      union all
      select l.id, l.student_id, ps.subject_id, l.ends_on, l.created_at, l.left_n
      from live l join public.package_subjects ps on ps.package_version_id = l.package_version_id
    ), ranked as (
      -- For each student and subject: the last one, and whether any goes on for longer.
      select v.id, v.student_id, v.subject_id,
             row_number() over (partition by v.student_id, v.subject_id order by v.ends_on desc, v.created_at desc, v.id desc) as n,
             bool_or(v.ends_on > v_today + c.ending_alert_days and coalesce(v.left_n > c.ending_alert_sessions, true))
               over (partition by v.student_id, v.subject_id) as covered
      from covers v
    )
    select l.id, st.id, st.student_number, st.full_name, private.subscription_title(l.subject_id, l.package_version_id),
           l.kind, l.ends_on, l.left_n, l.ends_on < v_today or coalesce(l.left_n <= 0, false)
    from (
      select x.* from live x
      where x.starts_on <= v_today and (x.ends_on <= v_today + c.ending_alert_days or x.left_n <= c.ending_alert_sessions)
        and (p_after_ends is null or (x.ends_on, x.id) > (p_after_ends, p_after_id))
        and x.id in (
          select r.id from ranked r
          join public.enrollments e on e.subject_id = r.subject_id and e.student_id = r.student_id and e.ended_at is null
          where r.n = 1 and not r.covered and (p_subject_id is null or r.subject_id = p_subject_id))
    ) l
    join public.students st on st.id = l.student_id and st.deleted_at is null
    order by l.ends_on, l.id
    limit least(greatest(coalesce(p_limit, 100), 1), 100);
end $$;
revoke all on function private.renewal_rows(uuid, uuid, date, uuid, integer) from public;

create or replace function public.renewals(
  p_subject_id uuid default null, p_after_ends date default null, p_after_id uuid default null, p_limit integer default 50
) returns table (subscription_id uuid, student_id uuid, student_number bigint, full_name text, title text,
                 kind public.subscription_kind, ends_on date, sessions_left integer, ended boolean)
language sql stable security definer set search_path = '' as $$
  select * from private.renewal_rows(private.sales_center(), p_subject_id, p_after_ends, p_after_id, coalesce(p_limit, 50))
$$;

-- ---------------------------------------------------------------------------
-- Owner and staff. Each part needs its permission; a missing part is null.
-- ---------------------------------------------------------------------------
create function public.center_dashboard(p_from date, p_to date) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_center uuid;
  v_owner boolean;
  v_reports boolean;
  v_dues boolean;
  v_cash boolean;
  v_today date;
  v_live date;
  v_months boolean := p_to - p_from > 31;
begin
  select c into v_center from (select private.centers_with_permission('reports.view') as c union select private.centers_with_permission('accounting.view')
                               union select private.centers_with_permission('cashbox.manage')) x limit 1;
  if v_center is null then raise exception 'forbidden' using errcode = 'PT403'; end if;
  if p_from is null or p_to is null or p_to < p_from or p_to > p_from + 366 then raise exception 'invalid period' using errcode = 'PT422'; end if;
  v_owner := v_center in (select private.my_owned_center_ids());
  v_reports := v_center in (select private.centers_with_permission('reports.view'));
  v_dues := v_center in (select private.centers_with_permission('accounting.view'));
  v_cash := v_center in (select private.centers_with_permission('cashbox.manage'));
  v_today := private.center_today(v_center);
  v_live := v_today - 1; -- from here on counted live
  return jsonb_build_object('today', v_today, 'by_month', v_months,
    'now', case when v_reports then jsonb_build_object(
      'students', (select count(*) from public.students s where s.center_id = v_center and s.deleted_at is null),
      'teachers', (select count(*) from public.center_members m where m.center_id = v_center and m.role = 'teacher' and m.deleted_at is null),
      'subjects', (select count(*) from public.subjects s where s.center_id = v_center and s.deleted_at is null),
      'subscriptions', (select count(*) from public.subscriptions u where u.center_id = v_center and u.cancelled_at is null and u.kind <> 'per_session'
                          and u.ends_on >= v_today and u.starts_on <= v_today and (u.sessions_total is null or u.sessions_used < u.sessions_total))) end,
    -- At most 100: the screen then says "100 or more".
    'renewals', case when v_reports or v_dues then (select count(*) from private.renewal_rows(v_center)) end,
    'attendance', case when v_reports then (
      with d as materialized (
        select s.business_date, s.subject_id, s.sessions_count as sessions, s.present_count as present, s.absent_count as absent
        from public.subject_daily_stats s where s.center_id = v_center and s.business_date between p_from and least(p_to, v_live - 1)
        union all
        select x.* from private.count_subject_days(v_center, greatest(p_from, v_live), least(p_to, v_today)) x
      )
      select jsonb_build_object('sessions', coalesce(sum(d.sessions), 0), 'present', coalesce(sum(d.present), 0), 'absent', coalesce(sum(d.absent), 0),
        'days', (select coalesce(jsonb_agg(jsonb_build_object('day', l.day, 'present', l.p, 'absent', l.a) order by l.day), '[]')
                 from (select case when v_months then date_trunc('month', x.business_date)::date else x.business_date end as day,
                              sum(x.present) as p, sum(x.absent) as a from d x group by 1 having sum(x.present + x.absent) > 0) l),
        -- Where students stay away most.
        'subjects', (select coalesce(jsonb_agg(jsonb_build_object('name', concat_ws(' · ', s.name, s.grade), 'present', w.p, 'absent', w.a)
                                               order by w.a::numeric / (w.p + w.a) desc, s.name, w.subject_id), '[]')
                     from (select x.subject_id, sum(x.present) as p, sum(x.absent) as a from d x group by 1 having sum(x.absent) > 0
                           order by sum(x.absent)::numeric / sum(x.present + x.absent) desc, 1 limit 5) w
                     join public.subjects s on s.id = w.subject_id))
      from d) end,
    'new', case when v_reports then (
      select jsonb_build_object(
        'students', (select count(*) from public.students s where s.center_id = v_center and s.deleted_at is null and s.created_at >= z.a and s.created_at < z.b)
          + coalesce(sum(t.new_students), 0),
        'subscriptions', (select count(*) from public.subscriptions u where u.center_id = v_center and u.kind <> 'per_session' and u.created_at >= z.a and u.created_at < z.b)
          + coalesce(sum(t.new_subscriptions), 0))
      from (select greatest(p_from, v_live)::timestamp at time zone c.timezone as a, (least(p_to, v_today) + 1)::timestamp at time zone c.timezone as b
            from public.centers c where c.id = v_center) z
      left join public.center_daily_stats t on t.center_id = v_center and t.business_date between p_from and least(p_to, v_live - 1)
      group by z.a, z.b) end,
    'money', case when v_cash then (
      with s as materialized (
        select x.business_date, x.kind, x.in_piasters - x.out_piasters as net from public.cashbox_daily_stats x
        where x.center_id = v_center and x.business_date between p_from and p_to and x.kind <> 'transfer')
      select jsonb_build_object(
        'income', coalesce(sum(s.net) filter (where s.kind in ('payment', 'income')), 0),
        'expenses', coalesce(-sum(s.net) filter (where s.kind = 'expense'), 0),
        'payouts', coalesce(-sum(s.net) filter (where s.kind = 'teacher_payout'), 0),
        'difference', (select coalesce(sum(d.difference_piasters), 0) from public.cashbox_days d where d.center_id = v_center and d.business_date between p_from and p_to),
        'days', (select coalesce(jsonb_agg(jsonb_build_object('day', l.day, 'income', l.i, 'spent', l.o) order by l.day), '[]')
                 from (select case when v_months then date_trunc('month', x.business_date)::date else x.business_date end as day,
                              coalesce(sum(x.net) filter (where x.kind in ('payment', 'income')), 0) as i,
                              coalesce(-sum(x.net) filter (where x.kind in ('expense', 'teacher_payout')), 0) as o from s x group by 1) l))
      from s) end,
    'dues', case when v_dues then (
      select jsonb_build_object('owed', coalesce(sum(b.balance) filter (where b.balance > 0), 0), 'teachers', count(*) filter (where b.balance > 0),
                                'waiting', count(*) filter (where b.pending > 0))
      from private.teacher_balances(v_center) b) end,
    -- Logins locked after repeated wrong passwords, this week.
    'lockouts', case when v_owner then (
      select count(*) from public.audit_log l where l.center_id = v_center and l.created_at >= now() - interval '7 days'
        and l.action in ('auth.lockout', 'auth.activation_lockout')) end);
end $$;

-- ---------------------------------------------------------------------------
-- Teacher: all his centers together
-- ---------------------------------------------------------------------------
create function public.teacher_dashboard() returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
declare
  v_me uuid := private.my_teacher_id();
  v_subjects uuid[];
  v_centers uuid[];
  c uuid;
begin
  if v_me is null then raise exception 'forbidden' using errcode = 'PT403'; end if;
  select coalesce(array_agg(s.id), '{}'), coalesce(array_agg(distinct s.center_id), '{}') into v_subjects, v_centers
  from public.subjects s where s.id in (select private.my_teaching_subject_ids()) and s.deleted_at is null;
  foreach c in array v_centers loop
    perform private.ensure_sessions(c, private.center_today(c));
  end loop;
  return jsonb_build_object(
    'students', (select count(distinct e.student_id) from public.enrollments e
                 join public.students s on s.id = e.student_id and s.deleted_at is null
                 where e.subject_id = any (v_subjects) and e.ended_at is null),
    'today', (
      select coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'center_id', s.center_id, 'center', x.name, 'subject', concat_ws(' · ', b.name, b.grade),
        'group', g.name, 'starts_at', s.starts_at, 'ends_at', s.ends_at, 'status', s.status,
        'expected', (select count(*) from private.expected_students(s)),
        'present', (select count(*) from public.attendance a where a.center_id = s.center_id and a.session_id = s.id
                    and a.business_date = s.business_date and a.status = 'present')) order by s.starts_at, s.id), '[]')
      from unnest(v_centers) t(id)
      join public.centers x on x.id = t.id
      join public.class_sessions s on s.center_id = t.id and s.business_date = private.center_today(t.id) and s.subject_id = any (v_subjects)
      join public.subjects b on b.id = s.subject_id
      left join public.subject_groups g on g.id = s.group_id),
    -- The last 30 days, per subject.
    'subjects', (
      select coalesce(jsonb_agg(jsonb_build_object('id', b.id, 'center', x.name, 'subject', concat_ws(' · ', b.name, b.grade),
        'students', (select count(*) from public.enrollments e where e.subject_id = b.id and e.ended_at is null),
        'present', coalesce(n.p, 0), 'absent', coalesce(n.a, 0)) order by x.name, b.name, b.grade, b.id), '[]')
      from public.subjects b join public.centers x on x.id = b.center_id
      left join (
        select d.subject_id, sum(d.present) as p, sum(d.absent) as a from (
          select s.subject_id, s.present_count as present, s.absent_count as absent
          from unnest(v_centers) t(id) join public.subject_daily_stats s on s.center_id = t.id and s.subject_id = any (v_subjects)
            and s.business_date between private.center_today(t.id) - 30 and private.center_today(t.id) - 2
          union all
          select l.subject_id, l.present, l.absent
          from unnest(v_centers) t(id), private.count_subject_days(t.id, private.center_today(t.id) - 1, private.center_today(t.id)) l) d
        group by 1) n on n.subject_id = b.id
      where b.id = any (v_subjects)),
    'exams', (
      select coalesce(jsonb_agg(jsonb_build_object('id', e.id, 'title', e.title, 'subject', concat_ws(' · ', b.name, b.grade), 'center', x.name,
        'held_on', e.held_on, 'max_score', e.max_score, 'published', e.published_at is not null, 'graded', n.graded, 'average', n.average)
        order by e.held_on desc, e.id desc), '[]')
      from (select y.* from public.exams y where y.center_id = any (v_centers) and y.subject_id = any (v_subjects) and y.deleted_at is null
            order by y.held_on desc, y.id desc limit 3) e
      join public.subjects b on b.id = e.subject_id join public.centers x on x.id = e.center_id
      cross join lateral (select count(r.score) as graded, round(avg(r.score), 2) as average from public.exam_results r
                          where r.center_id = e.center_id and r.exam_id = e.id) n),
    'dues', (select jsonb_build_object('month', m -> 'dues', 'balance', m -> 'balance') from public.my_dues() m));
end $$;

-- ---------------------------------------------------------------------------
-- Student: the same call as before, with more in it
-- ---------------------------------------------------------------------------
create or replace function public.my_student_home() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  st public.students%rowtype;
  v_today date;
  v_month date;
begin
  select * into st from public.students where id = (select private.my_student_id());
  if st.id is null then raise exception 'forbidden' using errcode = 'PT403'; end if;
  v_today := private.center_today(st.center_id);
  v_month := date_trunc('month', v_today)::date;
  return (
    select jsonb_build_object(
      'full_name', st.full_name, 'student_number', st.student_number, 'grade', st.grade, 'qr_token', st.qr_token,
      'center_name', c.name, 'center_code', c.code,
      'subjects', (
        select coalesce(jsonb_agg(jsonb_build_object(
          'name', sb.name, 'grade', sb.grade, 'teacher', t.full_name, 'group', g.name,
          'slots', (select coalesce(jsonb_agg(jsonb_build_object(
                      'id', x.id, 'group_id', x.group_id, 'weekday', x.weekday, 'starts_at', x.starts_at,
                      'duration_minutes', x.duration_minutes)), '[]')
                    from public.schedule_slots x
                    where x.center_id = e.center_id and x.subject_id = e.subject_id
                      and (x.group_id is null or e.group_id is null or x.group_id = e.group_id)))
          order by sb.name, sb.id), '[]')
        from public.enrollments e
        join public.subjects sb on sb.center_id = e.center_id and sb.id = e.subject_id
        left join public.teachers t on t.user_id = sb.teacher_user_id
        left join public.subject_groups g on g.id = e.group_id
        where e.center_id = st.center_id and e.student_id = st.id and e.ended_at is null),
      -- The next sessions within a week: the timetable without what was
      -- cancelled, and sessions added outside it.
      'next_sessions', (
        select coalesce(jsonb_agg(jsonb_build_object('subject', concat_ws(' · ', n.name, n.grade), 'starts_at', n.starts) order by n.starts, n.name), '[]')
        from (
          select sb.name, sb.grade, y.starts
          from public.enrollments e
          join public.subjects sb on sb.id = e.subject_id and sb.deleted_at is null
          cross join lateral (
            select ((d::date + x.starts_at) at time zone c.timezone) as starts
            from public.schedule_slots x, generate_series(v_today, v_today + 7, interval '1 day') d
            where x.center_id = e.center_id and x.subject_id = e.subject_id and extract(dow from d) = x.weekday
              and (x.group_id is null or e.group_id is null or x.group_id = e.group_id)
              and not exists (select 1 from public.class_sessions o where o.center_id = x.center_id and o.subject_id = x.subject_id
                              and o.group_id is not distinct from x.group_id and o.business_date = d::date and o.status = 'cancelled'
                              and o.starts_at = (d::date + x.starts_at) at time zone c.timezone)
            union
            select o.starts_at from public.class_sessions o
            where o.center_id = e.center_id and o.subject_id = e.subject_id and o.business_date between v_today and v_today + 7
              and o.status = 'scheduled' and (o.group_id is null or e.group_id is null or o.group_id = e.group_id)) y
          where e.center_id = st.center_id and e.student_id = st.id and e.ended_at is null and y.starts > now()
          order by y.starts, sb.name limit 3) n),
      'subscriptions', (
        select coalesce(jsonb_agg(jsonb_build_object('title', private.subscription_title(u.subject_id, u.package_version_id), 'ends_on', u.ends_on,
          'sessions_left', u.sessions_total - u.sessions_used,
          'ending', u.ends_on <= v_today + c.ending_alert_days or coalesce(u.sessions_total - u.sessions_used <= c.ending_alert_sessions, false))
          order by u.ends_on, u.id), '[]')
        from public.subscriptions u
        where u.center_id = st.center_id and u.student_id = st.id and u.cancelled_at is null and u.kind <> 'per_session'
          and u.ends_on >= v_today and (u.sessions_total is null or u.sessions_used < u.sessions_total)),
      'attendance', (
        select jsonb_build_object('present', count(*) filter (where a.status = 'present'), 'absent', count(*) filter (where a.status = 'absent'))
        from public.attendance a
        where a.center_id = st.center_id and a.student_id = st.id and a.business_date between v_month and v_today),
      'grades', (
        select coalesce(jsonb_agg(jsonb_build_object('title', x.title, 'subject', x.name, 'score', x.score, 'max_score', x.max_score,
          'rank', case when x.score is not null then r.higher + 1 end, 'tied', x.score is not null and r.same > 1) order by x.held_on desc, x.id desc), '[]')
        from (select e.id, e.title, e.held_on, e.max_score, y.score, concat_ws(' · ', s.name, s.grade) as name
              from public.exam_results y join public.exams e on e.id = y.exam_id and e.deleted_at is null and e.published_at is not null
              join public.subjects s on s.id = e.subject_id
              where y.center_id = st.center_id and y.student_id = st.id order by e.held_on desc, e.id desc limit 3) x
        cross join lateral (select count(*) filter (where z.score > x.score) as higher, count(*) filter (where z.score = x.score) as same
                            from public.exam_results z where z.center_id = st.center_id and z.exam_id = x.id and z.score is not null) r))
    from public.centers c where c.id = st.center_id);
end $$;

-- ---------------------------------------------------------------------------
-- Admin: what the nightly jobs found
-- ---------------------------------------------------------------------------
create function public.admin_problems() returns table (id bigint, at timestamptz, job text, center_name text, detail text)
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_column
begin
  perform private.require_platform_admin();
  return query select p.id, p.at, p.job, c.name, p.detail from private.job_problems p join public.centers c on c.id = p.center_id
    where p.at >= now() - interval '30 days' order by p.id desc limit 100;
end $$;

do $$
declare f regprocedure;
begin
  for f in select p.oid::regprocedure from pg_proc p where p.pronamespace = 'public'::regnamespace
    and p.proname in ('center_dashboard', 'teacher_dashboard', 'admin_problems') loop
    execute format('revoke all on function %s from public, anon', f);
    execute format('grant execute on function %s to authenticated', f);
  end loop;
end $$;
