-- Attendance online (step 10): sessions from the timetable, recording with the
-- consumption priority, corrections, closing with absences, sheets.
--
-- * Lock order everywhere: session, student, subscription. The student lock
--   makes "one session left" safe when two sessions scan him at once.
-- * Recording is one row per student and session; the row is its own record of
--   who and when. Every later change is kept in attendance_changes; closing,
--   reopening, cancelling and corrections are also written to audit_log.
-- * Teachers never get anything about money or coverage back (matrix §5).

-- ---------------------------------------------------------------------------
-- Who may do what
-- ---------------------------------------------------------------------------
-- 'staff', 'teacher' or null.
create function private.attendance_recorder(p_center_id uuid, p_subject_id uuid) returns text
language sql stable security definer set search_path = '' as $$
  select case
    when p_center_id in (select private.centers_with_permission('attendance.record')) then 'staff'
    when p_subject_id in (select private.my_teaching_subject_ids())
         and (select c.teachers_can_record_attendance from public.centers c where c.id = p_center_id) then 'teacher'
  end
$$;

create function private.attendance_reader_center_ids() returns setof uuid
language sql stable security definer set search_path = '' as $$
  select private.centers_with_permission('attendance.record')
  union select private.centers_with_permission('attendance.edit')
  union select private.centers_with_permission('reports.view')
$$;

-- The session, if the caller may record in it. A foreign session looks missing.
create function private.recordable_session(p_session_id uuid) returns public.class_sessions
language plpgsql volatile security definer set search_path = '' as $$
declare s public.class_sessions%rowtype;
begin
  select * into s from public.class_sessions where id = p_session_id for update;
  if s.id is null or private.attendance_recorder(s.center_id, s.subject_id) is null then
    raise exception 'session not found' using errcode = 'PT404';
  end if;
  return s;
end $$;

-- Whose absence counts: the session's group, or the whole subject (A30).
-- A student who joined after the day of the session is not expected.
create function private.expected_students(s public.class_sessions) returns setof uuid
language sql stable security definer set search_path = '' as $$
  select e.student_id
  from public.enrollments e
  join public.centers c on c.id = e.center_id
  where e.center_id = s.center_id and e.subject_id = s.subject_id and e.ended_at is null
    and (s.group_id is null or e.group_id = s.group_id)
    and e.created_at < ((s.business_date + 1)::timestamp at time zone c.timezone)
$$;

-- ---------------------------------------------------------------------------
-- Consumption
-- ---------------------------------------------------------------------------
-- What pays for this subject on this day (A11): package, then the subject's own
-- subscription, then a paid single session. Call with the student locked.
create function private.live_coverage(p_center_id uuid, p_student_id uuid, p_subject_id uuid, p_date date)
returns public.subscriptions
language sql volatile security definer set search_path = '' as $$
  select x from public.subscriptions x
  where x.center_id = p_center_id and x.student_id = p_student_id and x.cancelled_at is null
    and p_date between x.starts_on and x.ends_on
    and (x.sessions_total is null or x.sessions_used < x.sessions_total)
    and (x.subject_id = p_subject_id
         or exists (select 1 from public.package_subjects ps
                    where ps.package_version_id = x.package_version_id and ps.subject_id = p_subject_id))
  order by case x.kind when 'package' then 0 when 'monthly' then 1 when 'session_bundle' then 2 else 3 end,
           x.ends_on, x.created_at, x.id
  limit 1 for update of x
$$;

create function private.lock_student(p_center_id uuid, p_student_id uuid) returns void
language sql volatile security definer set search_path = '' as $$
  select 1 from public.students where id = p_student_id and center_id = p_center_id for no key update
$$;

-- Moves a row to absent, excused or void: gives back what it used and, for an
-- absence in a center that chose so (A32), uses up a bundle session.
create function private.change_attendance(r public.attendance, p_status public.attendance_status, p_reason text) returns void
language plpgsql volatile security definer set search_path = '' as $$
declare
  x public.subscriptions%rowtype;
begin
  if r.status = p_status then return; end if;
  perform private.lock_student(r.center_id, r.student_id);
  if r.subscription_id is not null then
    x := private.lock_subscription(r.center_id, r.subscription_id);
    if x.cancelled_at is null and x.sessions_total is not null then
      update public.subscriptions
         set sessions_used = greatest(sessions_used - 1, 0),
             -- The debt written by this attendance goes with it. Paid money
             -- stays: he may use the session that day, or it is refunded.
             cancelled_at = case when kind = 'per_session' and paid_piasters = 0 and discount_piasters = 0 then now() end,
             cancelled_by = case when kind = 'per_session' and paid_piasters = 0 and discount_piasters = 0 then (select auth.uid()) end,
             cancel_reason = case when kind = 'per_session' and paid_piasters = 0 and discount_piasters = 0 then btrim(p_reason) end
       where id = x.id;
    end if;
    x := null;
  end if;
  if p_status = 'absent' and (select c.absence_consumes_session from public.centers c where c.id = r.center_id) then
    x := private.live_coverage(r.center_id, r.student_id, r.subject_id, r.business_date);
    if x.kind = 'session_bundle' then
      update public.subscriptions set sessions_used = sessions_used + 1 where id = x.id;
    else
      x := null;
    end if;
  end if;
  update public.attendance
     set status = p_status, change_reason = btrim(p_reason), subscription_id = x.id,
         coverage = coalesce(x.kind::text, 'none')::public.attendance_coverage
   where id = r.id and business_date = r.business_date;
end $$;

-- ---------------------------------------------------------------------------
-- Sessions
-- ---------------------------------------------------------------------------
-- Creates the day's sessions from the timetable. A session cancelled by hand
-- is not created again.
create function private.ensure_sessions(p_center_id uuid, p_date date) returns void
language sql volatile security definer set search_path = '' as $$
  insert into public.class_sessions (center_id, subject_id, group_id, teacher_user_id, starts_at, ends_at, business_date)
  select t.center_id, t.subject_id, t.group_id, s.teacher_user_id, x.starts, x.starts + make_interval(mins => t.duration_minutes), p_date
  from public.schedule_slots t
  join public.centers c on c.id = t.center_id
  join public.subjects s on s.id = t.subject_id and s.deleted_at is null
  cross join lateral (select (p_date + t.starts_at) at time zone c.timezone as starts) x
  where t.center_id = p_center_id and t.weekday = extract(dow from p_date)
    and t.created_at < x.starts + make_interval(mins => t.duration_minutes)
    and not exists (select 1 from public.class_sessions o
                    where o.center_id = t.center_id and o.subject_id = t.subject_id
                      and o.group_id is not distinct from t.group_id and o.business_date = p_date and o.starts_at = x.starts)
  on conflict do nothing
$$;

-- The day's sessions, and with today also last week's sessions nobody closed.
create function public.session_day(p_center_id uuid, p_date date default null)
returns table (session_id uuid, subject text, grade text, group_name text, teacher text, starts_at timestamptz, ends_at timestamptz,
               business_date date, status public.session_status, expected integer, present integer, absent integer, can_record boolean)
language plpgsql volatile security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_staff boolean := p_center_id in (select private.attendance_reader_center_ids());
  v_subjects uuid[] := array(select s.id from public.subjects s
                             where s.center_id = p_center_id and s.id in (select private.my_teaching_subject_ids()));
  v_today date := private.center_today(p_center_id);
  v_date date := coalesce(p_date, v_today);
begin
  if not v_staff and cardinality(v_subjects) = 0 then
    -- A teacher of this center who has no subject yet simply has no sessions.
    if exists (select 1 from private.my_member_center_ids() m where m = p_center_id) and private.my_teacher_id() is not null then
      return;
    end if;
    raise exception 'forbidden' using errcode = 'PT403';
  end if;
  if v_date = v_today then
    perform private.ensure_sessions(p_center_id, v_today);
  end if;
  return query
    select s.id, sb.name, sb.grade, g.name, t.full_name, s.starts_at, s.ends_at, s.business_date, s.status,
           (select count(*)::integer from private.expected_students(s)),
           coalesce(n.present, 0), coalesce(n.absent, 0),
           s.status <> 'cancelled' and private.attendance_recorder(s.center_id, s.subject_id) is not null
    from public.class_sessions s
    join public.subjects sb on sb.id = s.subject_id
    left join public.subject_groups g on g.id = s.group_id
    left join public.teachers t on t.user_id = s.teacher_user_id
    left join lateral (
      select count(*) filter (where a.status = 'present')::integer as present,
             count(*) filter (where a.status = 'absent')::integer as absent
      from public.attendance a
      where a.center_id = s.center_id and a.session_id = s.id and a.business_date = s.business_date) n on true
    where s.center_id = p_center_id and (v_staff or s.subject_id = any (v_subjects))
      and s.business_date between case when v_date = v_today then v_date - 7 else v_date end and v_date
      and (s.business_date = v_date or s.status = 'scheduled')
    order by s.starts_at, s.id
    limit 500;
end $$;

-- A session outside the timetable.
create function public.create_session(p_subject_id uuid, p_starts_at timestamptz, p_minutes integer, p_group_id uuid default null)
returns uuid
language plpgsql volatile security definer set search_path = '' as $$
declare
  sb public.subjects%rowtype;
  s public.class_sessions%rowtype;
  v_today date;
begin
  select * into sb from public.subjects where id = p_subject_id and deleted_at is null for share;
  if sb.id is null or private.attendance_recorder(sb.center_id, sb.id) is null then
    raise exception 'subject not found' using errcode = 'PT404';
  end if;
  if p_group_id is not null and not exists (
       select 1 from public.subject_groups g where g.id = p_group_id and g.subject_id = sb.id and g.deleted_at is null) then
    raise exception 'group not found' using errcode = 'PT404';
  end if;
  v_today := private.center_today(sb.center_id);
  if p_starts_at is null or p_minutes is null or p_minutes not between 15 and 480
     or p_starts_at not between (v_today - 8)::timestamptz and (v_today + 62)::timestamptz then
    raise exception 'invalid session' using errcode = 'PT422';
  end if;
  begin
    insert into public.class_sessions (center_id, subject_id, group_id, teacher_user_id, starts_at, ends_at, business_date, created_by)
    values (sb.center_id, sb.id, p_group_id, sb.teacher_user_id, p_starts_at, p_starts_at + make_interval(mins => p_minutes),
            v_today, (select auth.uid()))
    returning * into s;
  exception when unique_violation then
    raise exception 'the same session exists' using errcode = 'PT409';
  end;
  perform private.write_audit(s.center_id, 'session.create', 'class_session', s.id::text,
    jsonb_build_object('subject', sb.id, 'starts_at', s.starts_at));
  return s.id;
end $$;

-- The session did not take place. Refused once somebody attended.
create function public.cancel_session(p_session_id uuid, p_reason text) returns void
language plpgsql volatile security definer set search_path = '' as $$
declare
  s public.class_sessions%rowtype := private.recordable_session(p_session_id);
  r public.attendance%rowtype;
begin
  if coalesce(char_length(btrim(p_reason)), 0) not between 3 and 200 then
    raise exception 'invalid reason' using errcode = 'PT422';
  end if;
  if s.status = 'cancelled' then return; end if;
  if s.status <> 'scheduled' or exists (
       select 1 from public.attendance a where a.center_id = s.center_id and a.session_id = s.id
         and a.business_date = s.business_date and a.status = 'present') then
    raise exception 'session has attendance' using errcode = 'PT409';
  end if;
  for r in select * from public.attendance a where a.center_id = s.center_id and a.session_id = s.id
             and a.business_date = s.business_date and a.status <> 'void' order by a.student_id loop
    perform private.change_attendance(r, 'void', p_reason);
  end loop;
  update public.class_sessions set status = 'cancelled', updated_by = (select auth.uid()) where id = s.id;
  perform private.write_audit(s.center_id, 'session.cancel', 'class_session', s.id::text, jsonb_build_object('reason', btrim(p_reason)));
end $$;

-- Ends the session (owner decision): every expected student without a record
-- becomes absent. Returns how many are absent.
create function public.close_session(p_session_id uuid) returns integer
language plpgsql volatile security definer set search_path = '' as $$
declare
  s public.class_sessions%rowtype := private.recordable_session(p_session_id);
  r public.attendance%rowtype;
  v_consumes boolean;
  v_absent integer;
begin
  if s.status = 'cancelled' then raise exception 'session is cancelled' using errcode = 'PT409'; end if;
  if s.starts_at > now() then raise exception 'session has not started' using errcode = 'PT422'; end if;
  if s.status = 'scheduled' then
    select c.absence_consumes_session into v_consumes from public.centers c where c.id = s.center_id;
    -- New rows start as void and turn absent below when an absence may cost a
    -- session, so there is one place that uses sessions up.
    insert into public.attendance (center_id, session_id, business_date, subject_id, student_id, status, method, recorded_at, recorded_by)
    select s.center_id, s.id, s.business_date, s.subject_id, e.x,
           case when v_consumes then 'void' else 'absent' end::public.attendance_status, 'auto', now(), (select auth.uid())
    from private.expected_students(s) e (x)
    order by e.x
    on conflict (center_id, session_id, business_date, subject_id, student_id) do nothing;
    for r in
      select a.* from public.attendance a
      where a.center_id = s.center_id and a.session_id = s.id and a.business_date = s.business_date and a.status = 'void'
        and a.student_id in (select private.expected_students(s))
      order by a.student_id
    loop
      perform private.change_attendance(r, 'absent', 'session closed');
    end loop;
    update public.class_sessions set status = 'closed', updated_by = (select auth.uid()) where id = s.id;
  end if;
  select count(*) into v_absent from public.attendance a
  where a.center_id = s.center_id and a.session_id = s.id and a.business_date = s.business_date and a.status = 'absent';
  if s.status = 'scheduled' then
    perform private.write_audit(s.center_id, 'session.close', 'class_session', s.id::text, jsonb_build_object('absent', v_absent));
  end if;
  return v_absent;
end $$;

-- Closed by mistake: the absences are taken back. The same day by whoever may
-- record, later only with attendance.edit.
create function public.reopen_session(p_session_id uuid) returns void
language plpgsql volatile security definer set search_path = '' as $$
declare
  s public.class_sessions%rowtype := private.recordable_session(p_session_id);
  r public.attendance%rowtype;
begin
  if s.status = 'scheduled' then return; end if;
  if s.status = 'cancelled' then raise exception 'session is cancelled' using errcode = 'PT409'; end if;
  if s.business_date <> private.center_today(s.center_id)
     and s.center_id not in (select private.centers_with_permission('attendance.edit')) then
    raise exception 'forbidden' using errcode = 'PT403';
  end if;
  for r in select * from public.attendance a where a.center_id = s.center_id and a.session_id = s.id
             and a.business_date = s.business_date and a.status = 'absent' order by a.student_id loop
    perform private.change_attendance(r, 'void', 'session reopened');
  end loop;
  update public.class_sessions set status = 'scheduled', updated_by = (select auth.uid()) where id = s.id;
  perform private.write_audit(s.center_id, 'session.reopen', 'class_session', s.id::text);
end $$;

-- ---------------------------------------------------------------------------
-- Recording
-- ---------------------------------------------------------------------------
-- One round trip for a card, a typed number or a name from the list. Answers
--   recorded, already, must_pay (price_piasters: ask, then call again with
--   p_let_in or p_pay_method), no_subscription, not_in_subject, not_found.
-- p_event_id is made by the app per scan: sending it again changes nothing.
-- A teacher is not told about money: the debt is written without asking.
create function public.record_attendance(
  p_session_id uuid, p_event_id uuid,
  p_card text default null, p_student_number bigint default null, p_student_id uuid default null,
  p_method public.attendance_method default 'scan',
  p_let_in boolean default false, p_pay_method public.payment_method default null, p_reason text default null
) returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
declare
  s public.class_sessions%rowtype;
  c public.centers%rowtype;
  st public.students%rowtype;
  e public.enrollments%rowtype;
  r public.attendance%rowtype;
  x public.subscriptions%rowtype;
  v_price public.subject_prices%rowtype;
  v_role text;
  v_money boolean;
  v_result text;
  v_left integer;
  v_reason text := nullif(btrim(p_reason), '');
  j jsonb;
begin
  if p_event_id is null or num_nonnulls(p_card, p_student_number, p_student_id) <> 1
     or p_method is null or p_method = 'auto' or char_length(v_reason) not between 3 and 200 then
    raise exception 'invalid attendance' using errcode = 'PT422';
  end if;
  -- Waits for a session that is being closed, not for other scans.
  select * into s from public.class_sessions where id = p_session_id for key share;
  if s.id is not null then v_role := private.attendance_recorder(s.center_id, s.subject_id); end if;
  if v_role is null then raise exception 'session not found' using errcode = 'PT404'; end if;
  if s.status = 'cancelled' then raise exception 'session is cancelled' using errcode = 'PT409'; end if;
  if s.business_date > private.center_today(s.center_id) then
    raise exception 'session is not today' using errcode = 'PT422';
  end if;
  if s.status = 'closed' then
    if s.center_id not in (select private.centers_with_permission('attendance.edit')) then
      raise exception 'session is closed' using errcode = 'PT409';
    end if;
    if v_reason is null then raise exception 'a reason is required' using errcode = 'PT422'; end if;
  end if;

  if p_card is not null then
    select * into st from public.students t
    where t.qr_token = substr(btrim(p_card), 5) and left(btrim(p_card), 4) = 'CP1.' and t.center_id = s.center_id and t.deleted_at is null
    for no key update;
  elsif p_student_number is not null then
    select * into st from public.students t
    where t.center_id = s.center_id and t.student_number = p_student_number and t.deleted_at is null for no key update;
  else
    select * into st from public.students t
    where t.id = p_student_id and t.center_id = s.center_id and t.deleted_at is null for no key update;
  end if;
  if st.id is not null then
    select * into e from public.enrollments n
    where n.student_id = st.id and n.subject_id = s.subject_id and n.ended_at is null;
  end if;
  if e.id is null then
    -- A teacher learns nothing about students who are not his.
    if v_role = 'teacher' then return jsonb_build_object('result', 'not_in_subject'); end if;
    if st.id is null then return jsonb_build_object('result', 'not_found'); end if;
  end if;
  j := jsonb_build_object('student', jsonb_build_object(
         'student_id', st.id, 'student_number', st.student_number, 'full_name', st.full_name, 'grade', st.grade));
  if e.id is null then return j || '{"result": "not_in_subject"}'; end if;

  select * into r from public.attendance a
  where a.center_id = s.center_id and a.session_id = s.id and a.business_date = s.business_date
    and a.subject_id = s.subject_id and a.student_id = st.id for update;
  if r.status = 'present' then
    v_result := case when r.id = p_event_id then 'recorded' else 'already' end;
    if r.subscription_id is not null then
      select * into x from public.subscriptions where id = r.subscription_id;
    end if;
  else
    if r.subscription_id is not null then
      -- His absence already used a session: that session now pays for this.
      select * into x from public.subscriptions where id = r.subscription_id;
    else
      x := private.live_coverage(s.center_id, st.id, s.subject_id, s.business_date);
      if x.id is null then
        select * into v_price from public.subject_prices p
        where p.center_id = s.center_id and p.subject_id = s.subject_id and p.model = 'per_session' and p.valid_to is null;
        if v_price.id is null then return j || '{"result": "no_subscription"}'; end if;
        if v_role = 'staff' and v_price.amount_piasters > 0 and not coalesce(p_let_in, false) and p_pay_method is null then
          return j || jsonb_build_object('result', 'must_pay', 'price_piasters', v_price.amount_piasters);
        end if;
        insert into public.subscriptions (center_id, student_id, kind, subject_id, subject_price_id, list_price_piasters,
                                          starts_on, ends_on, sessions_total, request_id, created_by)
        values (s.center_id, st.id, 'per_session', s.subject_id, v_price.id, v_price.amount_piasters,
                s.business_date, s.business_date, 1, p_event_id, (select auth.uid()))
        returning * into x;
        perform private.write_audit(s.center_id, 'subscription.create', 'subscription', x.id::text,
          jsonb_build_object('student', st.id, 'kind', x.kind, 'list_price', x.list_price_piasters, 'session', s.id));
      end if;
      if x.sessions_total is not null then
        update public.subscriptions set sessions_used = sessions_used + 1 where id = x.id returning * into x;
      end if;
    end if;
    if r.id is null then
      insert into public.attendance (id, center_id, session_id, business_date, subject_id, student_id, status, method,
                                     other_group, coverage, subscription_id, recorded_at, recorded_by, change_reason)
      values (p_event_id, s.center_id, s.id, s.business_date, s.subject_id, st.id, 'present', p_method,
              coalesce(e.group_id <> s.group_id, false), x.kind::text::public.attendance_coverage, x.id, now(), (select auth.uid()), v_reason)
      returning * into r;
    else
      update public.attendance
         set status = 'present', coverage = x.kind::text::public.attendance_coverage, subscription_id = x.id,
             change_reason = coalesce(v_reason, 'recorded again')
       where id = r.id and business_date = r.business_date returning * into r;
    end if;
    if s.status = 'closed' then
      perform private.write_audit(s.center_id, 'attendance.correct', 'attendance', r.id::text,
        jsonb_build_object('student', st.id, 'to', 'present', 'reason', v_reason));
    end if;
    -- Checks payments.collect itself; a refusal undoes the attendance too.
    if v_role = 'staff' and p_pay_method is not null and x.kind = 'per_session' and x.price_piasters > x.paid_piasters then
      perform public.collect_payment(x.id, x.price_piasters - x.paid_piasters, p_pay_method, p_event_id);
      select * into x from public.subscriptions where id = x.id;
    end if;
    v_result := 'recorded';
  end if;

  j := j || jsonb_build_object('result', v_result, 'other_group', r.other_group, 'at', greatest(r.recorded_at, case when r.change_reason is not null then r.updated_at end));
  if v_role = 'teacher' then return j; end if;
  select * into c from public.centers where id = s.center_id;
  v_left := x.sessions_total - x.sessions_used;
  j := j || jsonb_build_object(
    'coverage', r.coverage, 'sessions_left', case when x.kind = 'session_bundle' then v_left end,
    'ends_on', case when x.kind <> 'per_session' then x.ends_on end,
    'ending', case when x.kind = 'per_session' or x.id is null then false
                   else coalesce(v_left <= c.ending_alert_sessions, false) or x.ends_on - s.business_date <= c.ending_alert_days end);
  v_money := s.center_id in (select private.centers_with_permission('payments.collect'));
  if v_money then
    j := j || jsonb_build_object(
      'receipt_number', (select p.receipt_number from public.payments p where p.center_id = s.center_id and p.request_id = p_event_id),
      'due_piasters', (select coalesce(sum(u.price_piasters - u.paid_piasters), 0) from public.subscriptions u
                       where u.center_id = s.center_id and u.student_id = st.id and u.cancelled_at is null
                         and u.paid_piasters < u.list_price_piasters - u.discount_piasters));
  end if;
  return j;
end $$;

-- Marks a student absent, excused or void (never happened). Whoever may record
-- can mark a student who has no record yet, and can undo his own record for ten
-- minutes; anything else needs attendance.edit. The reason is mandatory.
create function public.correct_attendance(p_session_id uuid, p_student_id uuid, p_status public.attendance_status, p_reason text)
returns void
language plpgsql volatile security definer set search_path = '' as $$
declare
  s public.class_sessions%rowtype;
  r public.attendance%rowtype;
  v_old public.attendance_status;
  v_edit boolean;
  v_record boolean;
begin
  if p_status is null or p_status = 'present' or coalesce(char_length(btrim(p_reason)), 0) not between 3 and 200 then
    raise exception 'invalid correction' using errcode = 'PT422';
  end if;
  select * into s from public.class_sessions where id = p_session_id for key share;
  if s.id is not null then
    v_edit := s.center_id in (select private.centers_with_permission('attendance.edit'));
    v_record := private.attendance_recorder(s.center_id, s.subject_id) is not null;
  end if;
  if not coalesce(v_edit or v_record, false) then raise exception 'session not found' using errcode = 'PT404'; end if;
  if s.status = 'cancelled' then raise exception 'session is cancelled' using errcode = 'PT409'; end if;
  perform private.lock_student(s.center_id, p_student_id);
  select * into r from public.attendance a
  where a.center_id = s.center_id and a.session_id = s.id and a.business_date = s.business_date
    and a.subject_id = s.subject_id and a.student_id = p_student_id for update;
  v_old := r.status;
  if v_old = p_status then return; end if;
  if r.id is null then
    if p_status = 'void' then raise exception 'nothing recorded' using errcode = 'PT404'; end if;
    if s.status = 'closed' and not v_edit then raise exception 'session is closed' using errcode = 'PT409'; end if;
    if not exists (select 1 from public.enrollments n
                   where n.center_id = s.center_id and n.student_id = p_student_id and n.subject_id = s.subject_id and n.ended_at is null) then
      raise exception 'student not found' using errcode = 'PT404';
    end if;
    insert into public.attendance (center_id, session_id, business_date, subject_id, student_id, status, method, recorded_at, recorded_by, change_reason)
    values (s.center_id, s.id, s.business_date, s.subject_id, p_student_id, 'void', 'manual', now(), (select auth.uid()), btrim(p_reason))
    returning * into r;
  elsif not v_edit and not (
      p_status = 'void' and s.status = 'scheduled' and coalesce(r.updated_by, r.recorded_by) = (select auth.uid())
      and greatest(r.created_at, r.updated_at) > now() - interval '10 minutes') then
    raise exception 'only with attendance.edit' using errcode = 'PT403';
  end if;
  perform private.change_attendance(r, p_status, p_reason);
  perform private.write_audit(s.center_id, 'attendance.correct', 'attendance', r.id::text,
    jsonb_build_object('student', p_student_id, 'from', v_old, 'to', p_status, 'reason', btrim(p_reason)));
end $$;

-- ---------------------------------------------------------------------------
-- Sheets
-- ---------------------------------------------------------------------------
-- One session: everyone expected and everyone recorded. status is null for a
-- student with no record yet. unpaid_* only with payments.collect.
create function public.session_sheet(p_session_id uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  s public.class_sessions%rowtype;
  v_staff boolean;
  v_money boolean;
begin
  select * into s from public.class_sessions where id = p_session_id;
  v_staff := s.center_id in (select private.attendance_reader_center_ids());
  if s.id is null or not (v_staff or s.subject_id in (select private.my_teaching_subject_ids())) then
    raise exception 'session not found' using errcode = 'PT404';
  end if;
  v_money := s.center_id in (select private.centers_with_permission('payments.collect'));
  return (
    select jsonb_build_object(
      'session_id', s.id, 'subject_id', s.subject_id, 'subject', sb.name, 'grade', sb.grade, 'group_id', s.group_id, 'group_name', g.name,
      'teacher', t.full_name, 'starts_at', s.starts_at, 'ends_at', s.ends_at, 'business_date', s.business_date, 'status', s.status,
      'can_record', s.status <> 'cancelled' and private.attendance_recorder(s.center_id, s.subject_id) is not null,
      'can_edit', s.status <> 'cancelled' and s.center_id in (select private.centers_with_permission('attendance.edit')))
    from public.subjects sb
    left join public.subject_groups g on g.id = s.group_id
    left join public.teachers t on t.user_id = s.teacher_user_id
    where sb.id = s.subject_id
  ) || jsonb_build_object('students', (
    select coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
      'student_id', st.id, 'student_number', st.student_number, 'full_name', st.full_name, 'grade', st.grade,
      'status', nullif(a.status, 'void'), 'at', case when a.status = 'present' then a.recorded_at end,
      'other_group', nullif(a.other_group, false), 'expected', x.id is not null,
      'mine', a.status = 'present' and s.status = 'scheduled' and coalesce(a.updated_by, a.recorded_by) = (select auth.uid())
              and greatest(a.created_at, a.updated_at) > now() - interval '10 minutes',
      'unpaid_piasters', case when v_money and u.cancelled_at is null then nullif(u.price_piasters - u.paid_piasters, 0) end,
      'subscription_id', case when v_money and u.cancelled_at is null and u.price_piasters > u.paid_piasters then u.id end))
      order by st.student_number), '[]')
    from (select private.expected_students(s) as id) x
    full join (select * from public.attendance a0 where a0.center_id = s.center_id and a0.session_id = s.id
                 and a0.business_date = s.business_date) a on a.student_id = x.id
    join public.students st on st.id = coalesce(x.id, a.student_id) and st.center_id = s.center_id
    left join public.subscriptions u on v_money and u.id = a.subscription_id
    where x.id is not null or a.status <> 'void'));
end $$;

-- One month of one student; null means the signed-in student.
create function public.student_attendance(p_student_id uuid default null, p_month date default null) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  st public.students%rowtype;
  v_all boolean;
  v_from date;
begin
  select * into st from public.students where id = coalesce(p_student_id, (select private.my_student_id()));
  v_all := st.id = (select private.my_student_id()) or st.center_id in (select private.attendance_reader_center_ids());
  if st.id is null or not (coalesce(v_all, false) or exists (
       select 1 from public.enrollments n where n.student_id = st.id and n.ended_at is null
         and n.subject_id in (select private.my_teaching_subject_ids()))) then
    raise exception 'student not found' using errcode = 'PT404';
  end if;
  v_from := date_trunc('month', coalesce(p_month, private.center_today(st.center_id)))::date;
  return (
    with rows as materialized (
      select a.business_date, a.status, a.other_group, cs.starts_at, sb.name as subject, sb.id as subject_id
      from public.attendance a
      join public.class_sessions cs on cs.id = a.session_id
      join public.subjects sb on sb.id = a.subject_id
      where a.center_id = st.center_id and a.student_id = st.id and a.status <> 'void'
        and a.business_date >= v_from and a.business_date < (v_from + interval '1 month')::date
        and (coalesce(v_all, false) or a.subject_id in (select private.my_teaching_subject_ids()))
    )
    select jsonb_build_object('month', v_from,
      'subjects', (select coalesce(jsonb_agg(to_jsonb(y) order by y.subject, y.subject_id), '[]') from (
        select w.subject_id, w.subject, count(*) filter (where w.status = 'present') as present,
               count(*) filter (where w.status = 'absent') as absent, count(*) filter (where w.status = 'excused') as excused
        from rows w group by 1, 2) y),
      'rows', (select coalesce(jsonb_agg(jsonb_build_object('starts_at', w.starts_at, 'subject', w.subject, 'status', w.status)
                 order by w.starts_at desc), '[]') from rows w)));
end $$;

-- Counts per student over a period: the attendance sheet of a subject, or with
-- p_absent_only the absence list (most absences first).
create function public.attendance_summary(p_center_id uuid, p_from date, p_to date, p_subject_id uuid default null, p_absent_only boolean default false)
returns table (student_id uuid, student_number bigint, full_name text, grade text, present integer, absent integer, excused integer)
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_subjects uuid[];
begin
  if p_from is null or p_to is null or p_to < p_from or p_to - p_from > 92 then
    raise exception 'invalid period' using errcode = 'PT422';
  end if;
  select array_agg(s.id) into v_subjects from public.subjects s
  where s.center_id = p_center_id and (p_subject_id is null or s.id = p_subject_id)
    and (p_center_id in (select private.attendance_reader_center_ids()) or s.id in (select private.my_teaching_subject_ids()));
  if v_subjects is null then
    if p_subject_id is null and p_center_id in (select private.attendance_reader_center_ids()) then return; end if;
    raise exception 'subject not found' using errcode = 'PT404';
  end if;
  return query
    select st.id, st.student_number, st.full_name, st.grade, n.present, n.absent, n.excused
    from (select a.student_id as sid, count(*) filter (where a.status = 'present')::integer as present,
                 count(*) filter (where a.status = 'absent')::integer as absent,
                 count(*) filter (where a.status = 'excused')::integer as excused
          from public.attendance a
          where a.center_id = p_center_id and a.subject_id = any (v_subjects)
            and a.business_date between p_from and p_to and a.status <> 'void'
          group by a.student_id) n
    join public.students st on st.id = n.sid and st.center_id = p_center_id and st.deleted_at is null
    where not coalesce(p_absent_only, false) or n.absent > 0
    order by case when coalesce(p_absent_only, false) then -n.absent else 0 end, st.student_number
    limit 2000;
end $$;

do $$
declare f regprocedure;
begin
  for f in select p.oid::regprocedure from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           where n.nspname = 'private' and p.proname in (
             'attendance_recorder', 'attendance_reader_center_ids', 'recordable_session', 'expected_students',
             'live_coverage', 'lock_student', 'change_attendance', 'ensure_sessions') loop
    execute format('revoke all on function %s from public', f);
  end loop;
  for f in select p.oid::regprocedure from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           where n.nspname = 'public' and p.proname in (
             'session_day', 'create_session', 'cancel_session', 'close_session', 'reopen_session',
             'record_attendance', 'correct_attendance', 'session_sheet', 'student_attendance', 'attendance_summary') loop
    execute format('revoke all on function %s from public, anon', f);
    execute format('grant execute on function %s to authenticated', f);
  end loop;
end $$;
