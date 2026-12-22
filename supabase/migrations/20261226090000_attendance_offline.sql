-- Attendance offline (step 11): what a phone keeps for working without internet,
-- and one call that takes its events afterwards.
--
-- * Offline events follow the same rules as online ones: both go through
--   private.record_one.
-- * Lock order: sessions, students, subscriptions, receipt counter. A batch
--   takes every session first, then every student, each in id order, and posts
--   its payments last; so two phones and the desk cannot deadlock.
-- * Every event gets an answer. What cannot be recorded, and cash that cannot be
--   posted, comes back for a person to look at and is written to audit_log.

-- ---------------------------------------------------------------------------
-- Recording, shared by the online call and the batch
-- ---------------------------------------------------------------------------
-- p_offline_at: when the phone recorded it; null for an online call.
create function private.record_one(
  p_session_id uuid, p_event_id uuid,
  p_card text, p_student_number bigint, p_student_id uuid, p_method public.attendance_method,
  p_let_in boolean, p_pay_method public.payment_method, p_reason text, p_offline_at timestamptz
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
    if s.center_id not in (select private.centers_with_permission('attendance.edit'))
       -- Scanned without internet before somebody ended the session.
       and not coalesce(p_offline_at < s.updated_at and s.business_date >= private.center_today(s.center_id) - 7, false) then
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
  if r.status = 'present' or (p_offline_at is not null and r.id = p_event_id) then
    -- The second: it arrived before and was corrected since; the correction stays.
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
              coalesce(e.group_id <> s.group_id, false), x.kind::text::public.attendance_coverage, x.id, coalesce(p_offline_at, now()), (select auth.uid()), v_reason)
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

revoke all on function private.record_one(uuid, uuid, text, bigint, uuid, public.attendance_method, boolean,
                                          public.payment_method, text, timestamptz) from public;

create or replace function public.record_attendance(
  p_session_id uuid, p_event_id uuid,
  p_card text default null, p_student_number bigint default null, p_student_id uuid default null,
  p_method public.attendance_method default 'scan',
  p_let_in boolean default false, p_pay_method public.payment_method default null, p_reason text default null
) returns jsonb
language sql volatile security definer set search_path = '' as $$
  select private.record_one(p_session_id, p_event_id, p_card, p_student_number, p_student_id, p_method,
                            p_let_in, p_pay_method, p_reason, null)
$$;

-- ---------------------------------------------------------------------------
-- The batch
-- ---------------------------------------------------------------------------
-- p_events: 1 to 200 of {id, session_id, student_id, method, recorded_at,
-- cash_piasters}. cash_piasters is what the staff member took at the door.
-- Answers one {id, result, receipt_number, cash_left_piasters} per event:
--   recorded, already                       nothing left to do
--   no_subscription, not_in_subject, not_found, session_not_found,
--   session_cancelled, session_closed, too_old, refused       not recorded
-- cash_left_piasters: money in hand that no session accounts for.
-- Sending a batch again changes nothing.
create or replace function public.sync_attendance(p_center_id uuid, p_events jsonb) returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
declare
  v_today date;
  v_money boolean;
  v_cash bigint;
  v_paid bigint;
  v_receipt text;
  v_result text;
  v_answers jsonb := jsonb_build_object();
  ev record;
  s public.class_sessions%rowtype;
  x public.subscriptions%rowtype;
begin
  if not (
    exists (select 1 from private.centers_with_permission('attendance.record') c where c = p_center_id)
    or exists ( -- A5: teachers, if the center allows it (own sessions: checked per event)
      select 1 from public.centers c
      where c.id = p_center_id and c.teachers_can_record_attendance
        and exists (select 1 from public.subjects sb
                    where sb.center_id = c.id and sb.id in (select private.my_teaching_subject_ids())))
  ) then
    raise exception 'forbidden' using errcode = 'PT403';
  end if;
  if p_events is null or jsonb_typeof(p_events) <> 'array' then
    raise exception 'events must be an array' using errcode = 'PT422';
  end if;
  if jsonb_array_length(p_events) not between 1 and 200 then
    raise exception 'send 1 to 200 events' using errcode = 'PT422';
  end if;
  begin
    if exists (
      select 1 from jsonb_to_recordset(p_events) e (id uuid, session_id uuid, student_id uuid, method public.attendance_method,
                                                    recorded_at timestamptz, cash_piasters bigint)
      where e.id is null or e.session_id is null or e.student_id is null or e.method is null or e.method = 'auto'
         or e.recorded_at is null or not isfinite(e.recorded_at) or e.cash_piasters not between 1 and 100000000)
       or (select count(distinct e ->> 'id') from jsonb_array_elements(p_events) e) <> jsonb_array_length(p_events) then
      raise exception 'invalid event' using errcode = 'PT422';
    end if;
  exception when data_exception then
    raise exception 'invalid event' using errcode = 'PT422';
  end;

  v_today := private.center_today(p_center_id);
  v_money := p_center_id in (select private.centers_with_permission('payments.collect'));
  perform 1 from public.class_sessions c
  where c.center_id = p_center_id and c.id in (select (e ->> 'session_id')::uuid from jsonb_array_elements(p_events) e)
  order by c.id for key share;
  perform 1 from public.students t
  where t.center_id = p_center_id and t.id in (select (e ->> 'student_id')::uuid from jsonb_array_elements(p_events) e)
  order by t.id for no key update;

  for ev in
    select * from jsonb_to_recordset(p_events) e (id uuid, session_id uuid, student_id uuid, method public.attendance_method,
                                                  recorded_at timestamptz, cash_piasters bigint)
    order by e.student_id, e.recorded_at, e.id
  loop
    select * into s from public.class_sessions c where c.id = ev.session_id and c.center_id = p_center_id;
    if s.id is null or private.attendance_recorder(s.center_id, s.subject_id) is null then
      v_result := 'session_not_found';
    elsif s.status = 'cancelled' then
      v_result := 'session_cancelled';
    elsif s.business_date < v_today - 31 then
      v_result := 'too_old';
    else
      begin
        v_result := private.record_one(
          s.id, ev.id, null, null, ev.student_id, ev.method, true, null, case when s.status = 'closed' then 'recorded offline' end,
          -- A wrong clock on the phone cannot move it far from the session.
          least(greatest(ev.recorded_at, s.starts_at - interval '1 day'), now())) ->> 'result';
      exception
        when sqlstate 'PT409' then v_result := 'session_closed';
        when sqlstate 'PT404' then v_result := 'session_not_found';
        when sqlstate 'PT422' then v_result := 'refused';
      end;
    end if;
    -- Lock what the cash may go to now, before any payment takes the counter.
    if ev.cash_piasters is not null then
      perform 1 from public.subscriptions u
      where u.id = (select a.subscription_id from public.attendance a
                    where a.center_id = p_center_id and a.session_id = ev.session_id and a.business_date = s.business_date
                      and a.subject_id = s.subject_id and a.student_id = ev.student_id)
      for update;
    end if;
    v_answers := v_answers || jsonb_build_object(ev.id::text, jsonb_build_object('id', ev.id, 'result', v_result));
  end loop;

  for ev in
    select * from jsonb_to_recordset(p_events) e (id uuid, session_id uuid, student_id uuid, method public.attendance_method,
                                                  recorded_at timestamptz, cash_piasters bigint)
    order by e.student_id, e.recorded_at, e.id
  loop
    v_result := v_answers -> ev.id::text ->> 'result';
    v_cash := ev.cash_piasters;
    if v_cash is not null then
      select p.amount_piasters, p.receipt_number into v_paid, v_receipt from public.payments p
      where p.center_id = p_center_id and p.request_id = ev.id;
      if v_paid is null and v_money and v_result in ('recorded', 'already') then
        select u.* into x from public.attendance a
        join public.class_sessions c on c.id = a.session_id and c.business_date = a.business_date
        join public.subscriptions u on u.id = a.subscription_id
        where a.center_id = p_center_id and a.session_id = ev.session_id and a.student_id = ev.student_id;
        -- Only the price of this session. Anything else is for a person to decide.
        if x.kind = 'per_session' and x.cancelled_at is null and x.price_piasters > x.paid_piasters then
          v_paid := least(v_cash, x.price_piasters - x.paid_piasters);
          select c.receipt_number into v_receipt from public.collect_payment(x.id, v_paid, 'cash', ev.id) c;
        end if;
      end if;
      v_cash := v_cash - coalesce(v_paid, 0);
      v_answers := jsonb_set(v_answers, array[ev.id::text], v_answers -> ev.id::text || jsonb_strip_nulls(
        jsonb_build_object('receipt_number', v_receipt, 'cash_left_piasters', nullif(v_cash, 0))));
    end if;
    if v_result not in ('recorded', 'already') or v_cash > 0 then
      perform private.write_audit(p_center_id, 'attendance.sync_review', 'class_session', ev.session_id::text,
        jsonb_strip_nulls(jsonb_build_object('event', ev.id, 'student', ev.student_id, 'result', v_result,
                                             'recorded_at', ev.recorded_at, 'cash_left', nullif(v_cash, 0))));
    end if;
  end loop;
  return (select jsonb_agg(v_answers -> (e ->> 'id')::uuid::text) from jsonb_array_elements(p_events) e);
end $$;

-- ---------------------------------------------------------------------------
-- What the phone keeps
-- ---------------------------------------------------------------------------
-- Sessions of today and tomorrow (a phone may start the day without internet)
-- and earlier ones nobody closed, as far as the caller may record in them, with
-- the students of their subjects.
-- * Cards are sent as hashes: enough to recognise a card, useless for making one.
-- * A teacher gets only whether the student may enter (matrix §5).
create function public.offline_pack(p_center_id uuid) returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
declare
  c public.centers%rowtype;
  v_today date := private.center_today(p_center_id);
  v_staff boolean := p_center_id in (select private.centers_with_permission('attendance.record'));
  v_money boolean := p_center_id in (select private.centers_with_permission('payments.collect'));
  v_sessions jsonb;
begin
  -- session_day checks the caller, so it comes before anything is written.
  select coalesce(jsonb_agg(to_jsonb(d)), '[]') into v_sessions
  from public.session_day(p_center_id) d where d.can_record;
  perform private.ensure_sessions(p_center_id, v_today + 1);
  select v_sessions || coalesce(jsonb_agg(to_jsonb(d)), '[]') into v_sessions
  from public.session_day(p_center_id, v_today + 1) d where d.can_record;
  select * into c from public.centers where id = p_center_id;

  return jsonb_build_object(
    'at', now(), 'today', v_today, 'ending_sessions', c.ending_alert_sessions, 'ending_days', c.ending_alert_days,
    'sessions', (
      select coalesce(jsonb_agg(d || jsonb_build_object(
        'subject_id', s.subject_id, 'group_id', s.group_id,
        'can_edit', p_center_id in (select private.centers_with_permission('attendance.edit')),
        'marks', (select coalesce(jsonb_object_agg(a.student_id, jsonb_build_object('status', a.status, 'at', a.recorded_at)), '{}')
                  from public.attendance a where a.center_id = p_center_id and a.session_id = s.id
                    and a.business_date = s.business_date and a.status <> 'void')) order by s.starts_at, s.id), '[]')
      from jsonb_array_elements(v_sessions) d join public.class_sessions s on s.id = (d ->> 'session_id')::uuid),
    'subjects', (
      select coalesce(jsonb_agg(jsonb_build_object(
        'subject_id', sb.subject_id, 'price_piasters', case when v_staff then pr.amount_piasters end,
        'students', (
          select coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
            'student_id', st.id, 'student_number', st.student_number, 'full_name', st.full_name, 'grade', st.grade,
            'group_id', e.group_id, 'card', left(encode(sha256(convert_to('CP1.' || st.qr_token, 'UTF8')), 'hex'), 32),
            'allowed', x.id is not null or pr.id is not null,
            'coverage', case when v_staff then x.kind end,
            'sessions_left', case when v_staff and x.kind = 'session_bundle' then x.sessions_total - x.sessions_used end,
            'ends_on', case when v_staff and x.kind <> 'per_session' then x.ends_on end,
            'due_piasters', case when v_money then nullif(du.due, 0) end)) order by st.student_number), '[]')
          from public.enrollments e
          join public.students st on st.id = e.student_id and st.center_id = p_center_id and st.deleted_at is null
          left join lateral ( -- the same choice as private.live_coverage, without locking
            select u.id, u.kind, u.sessions_total, u.sessions_used, u.ends_on from public.subscriptions u
            where u.center_id = p_center_id and u.student_id = st.id and u.cancelled_at is null
              and v_today between u.starts_on and u.ends_on
              and (u.sessions_total is null or u.sessions_used < u.sessions_total)
              and (u.subject_id = sb.subject_id
                   or exists (select 1 from public.package_subjects ps
                              where ps.package_version_id = u.package_version_id and ps.subject_id = sb.subject_id))
            order by case u.kind when 'package' then 0 when 'monthly' then 1 when 'session_bundle' then 2 else 3 end,
                     u.ends_on, u.created_at, u.id
            limit 1) x on true
          left join lateral (
            select sum(u.price_piasters - u.paid_piasters) as due from public.subscriptions u
            where v_money and u.center_id = p_center_id and u.student_id = st.id and u.cancelled_at is null
              and u.paid_piasters < u.list_price_piasters - u.discount_piasters) du on true
          where e.center_id = p_center_id and e.subject_id = sb.subject_id and e.ended_at is null))), '[]')
      from (select distinct s.subject_id from jsonb_array_elements(v_sessions) d
            join public.class_sessions s on s.id = (d ->> 'session_id')::uuid) sb
      left join public.subject_prices pr on pr.center_id = p_center_id and pr.subject_id = sb.subject_id
        and pr.model = 'per_session' and pr.valid_to is null));
end $$;

-- ---------------------------------------------------------------------------
-- Tomorrow's sessions now exist early, so they follow the timetable until they
-- start: a removed slot takes its session along, a new teacher takes it over.
-- ---------------------------------------------------------------------------
create function private.drop_planned_sessions() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  delete from public.class_sessions s
  using public.centers c
  where c.id = old.center_id and s.center_id = old.center_id and s.subject_id = old.subject_id
    and s.group_id is not distinct from old.group_id
    and s.business_date >= private.center_today(old.center_id) and s.starts_at > now()
    and s.status = 'scheduled' and s.created_by is null
    and extract(dow from s.business_date) = old.weekday and (s.starts_at at time zone c.timezone)::time = old.starts_at
    and not exists (select 1 from public.attendance a
                    where a.center_id = s.center_id and a.session_id = s.id and a.business_date = s.business_date);
  return old;
end $$;
revoke all on function private.drop_planned_sessions() from public;
create trigger schedule_slots_sessions after delete on public.schedule_slots
  for each row execute function private.drop_planned_sessions();

create function private.hand_over_sessions() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  update public.class_sessions s set teacher_user_id = new.teacher_user_id
  where s.center_id = new.center_id and s.subject_id = new.id and s.status = 'scheduled'
    and s.business_date >= private.center_today(new.center_id) and s.starts_at > now();
  return new;
end $$;
revoke all on function private.hand_over_sessions() from public;
create trigger subjects_sessions after update of teacher_user_id on public.subjects
  for each row when (old.teacher_user_id is distinct from new.teacher_user_id) execute function private.hand_over_sessions();

revoke all on function public.offline_pack(uuid) from public, anon;
grant execute on function public.offline_pack(uuid) to authenticated;
