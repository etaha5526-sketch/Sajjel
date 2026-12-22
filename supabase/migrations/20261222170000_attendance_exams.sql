-- Groups, class sessions, attendance (partitioned), exams, teacher notes.
-- Tables, constraints and read policies; the writing RPCs arrive with their
-- modules, so clients have no write path here yet.

create type public.session_status as enum ('scheduled', 'closed', 'cancelled');
create type public.attendance_status as enum ('present', 'absent', 'excused', 'void');
create type public.attendance_method as enum ('scan', 'typed', 'manual', 'auto');
create type public.attendance_coverage as enum ('package', 'session_bundle', 'monthly', 'per_session', 'none');

-- ---------------------------------------------------------------------------
-- Center settings (owner)
-- ---------------------------------------------------------------------------
alter table public.centers
  add column absence_consumes_session boolean not null default false,
  add column ending_alert_sessions smallint not null default 2 check (ending_alert_sessions between 0 and 20),
  add column ending_alert_days smallint not null default 5 check (ending_alert_days between 0 and 60),
  add column guardian_report_weekday smallint not null default 5 check (guardian_report_weekday between 0 and 6), -- 0 = Sunday
  add column guardian_report_time time not null default '18:00';
grant update (absence_consumes_session, ending_alert_sessions, ending_alert_days,
              guardian_report_weekday, guardian_report_time) on public.centers to authenticated;

create or replace function private.audit_center_update() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  perform private.write_audit(new.id, 'center.update', 'center', new.id::text,
    jsonb_build_object(
      'name_changed', new.name is distinct from old.name,
      'status', jsonb_build_object('from', old.status, 'to', new.status),
      'require_activation_code', new.require_activation_code,
      'teachers_can_record_attendance', new.teachers_can_record_attendance,
      'absence_consumes_session', new.absence_consumes_session,
      'ending_alert', jsonb_build_array(new.ending_alert_sessions, new.ending_alert_days),
      'guardian_report', jsonb_build_array(new.guardian_report_weekday, new.guardian_report_time)));
  return new;
end $$;

-- ---------------------------------------------------------------------------
-- Groups: optional. Absence is counted against the session's group.
-- ---------------------------------------------------------------------------
create table public.subject_groups (
  id uuid primary key default gen_random_uuid(),
  center_id uuid not null,
  subject_id uuid not null,
  name text not null check (char_length(btrim(name)) between 1 and 60),
  created_by uuid,
  created_at timestamptz not null default now(),
  updated_by uuid,
  updated_at timestamptz not null default now(),
  deleted_at timestamptz,
  unique (center_id, subject_id, id),
  foreign key (center_id, subject_id) references public.subjects (center_id, id)
);
create unique index subject_groups_active_name on public.subject_groups (subject_id, lower(name)) where deleted_at is null;
create trigger subject_groups_touch before update on public.subject_groups
  for each row execute function private.touch_updated();

-- Weekly timetable in the center's local time; group null = the whole subject.
create table public.schedule_slots (
  id uuid primary key default gen_random_uuid(),
  center_id uuid not null,
  subject_id uuid not null,
  group_id uuid,
  weekday smallint not null check (weekday between 0 and 6), -- 0 = Sunday
  starts_at time not null,
  duration_minutes smallint not null check (duration_minutes between 15 and 480),
  created_by uuid,
  created_at timestamptz not null default now(),
  unique nulls not distinct (center_id, subject_id, group_id, weekday, starts_at),
  foreign key (center_id, subject_id) references public.subjects (center_id, id),
  foreign key (center_id, subject_id, group_id) references public.subject_groups (center_id, subject_id, id)
);

alter table public.enrollments
  add column group_id uuid,
  add foreign key (center_id, subject_id, group_id) references public.subject_groups (center_id, subject_id, id);
create index enrollments_group_idx on public.enrollments (center_id, subject_id, group_id);

-- ---------------------------------------------------------------------------
-- Class sessions
-- ---------------------------------------------------------------------------
create table public.class_sessions (
  id uuid primary key default gen_random_uuid(),
  center_id uuid not null,
  subject_id uuid not null,
  group_id uuid,
  teacher_user_id uuid, -- who taught it; the subject's teacher may change later
  starts_at timestamptz not null,
  ends_at timestamptz not null,
  business_date date not null, -- set by trigger from starts_at, center timezone
  status public.session_status not null default 'scheduled',
  created_by uuid,
  created_at timestamptz not null default now(),
  updated_by uuid,
  updated_at timestamptz not null default now(),
  unique (center_id, id, business_date, subject_id),
  foreign key (center_id, subject_id) references public.subjects (center_id, id),
  foreign key (center_id, subject_id, group_id) references public.subject_groups (center_id, subject_id, id),
  foreign key (center_id, teacher_user_id) references public.center_members (center_id, user_id),
  constraint class_sessions_period check (ends_at > starts_at and ends_at <= starts_at + interval '8 hours')
);
create unique index class_sessions_no_duplicate on public.class_sessions (subject_id, group_id, starts_at)
  nulls not distinct where status <> 'cancelled';
create index class_sessions_day_idx on public.class_sessions (center_id, business_date, starts_at);
create index class_sessions_group_idx on public.class_sessions (center_id, subject_id, group_id, business_date);
create index class_sessions_teacher_idx on public.class_sessions (center_id, teacher_user_id, business_date);

create function private.set_session_date() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  select (new.starts_at at time zone c.timezone)::date into new.business_date
  from public.centers c where c.id = new.center_id;
  return new;
end $$;
revoke all on function private.set_session_date() from public;
create trigger class_sessions_date before insert or update on public.class_sessions
  for each row execute function private.set_session_date();
create trigger class_sessions_touch before update on public.class_sessions
  for each row execute function private.touch_updated();

-- ---------------------------------------------------------------------------
-- Attendance: one row per student and session, partitioned by session date.
-- id is the client's event id (idempotency key). The foreign key pins the date
-- to the session, so the unique key really means "once per session".
-- A mistake is a status change (void = never happened) kept in
-- attendance_changes; rows are never deleted.
-- ---------------------------------------------------------------------------
create table public.attendance (
  id uuid not null default gen_random_uuid(),
  center_id uuid not null,
  session_id uuid not null,
  business_date date not null,
  subject_id uuid not null,
  student_id uuid not null,
  status public.attendance_status not null,
  method public.attendance_method not null,
  other_group boolean not null default false, -- came with a group that is not his
  coverage public.attendance_coverage not null default 'none', -- what paid for it
  subscription_id uuid,
  recorded_at timestamptz not null, -- device time of the scan
  recorded_by uuid,
  created_at timestamptz not null default now(),
  change_reason text check (char_length(btrim(change_reason)) between 3 and 200),
  updated_by uuid,
  updated_at timestamptz not null default now(),
  primary key (id, business_date),
  unique (center_id, session_id, business_date, subject_id, student_id),
  foreign key (center_id, session_id, business_date, subject_id)
    references public.class_sessions (center_id, id, business_date, subject_id),
  foreign key (center_id, student_id) references public.students (center_id, id),
  foreign key (center_id, subject_id) references public.subjects (center_id, id),
  foreign key (center_id, subscription_id) references public.subscriptions (center_id, id),
  constraint attendance_coverage_link check ((coverage = 'none') = (subscription_id is null))
) partition by range (business_date);
create index attendance_student_idx on public.attendance (center_id, student_id, business_date desc);
create index attendance_subject_idx on public.attendance (center_id, subject_id, business_date desc);
create index attendance_subscription_idx on public.attendance (center_id, subscription_id) where subscription_id is not null;

create table public.attendance_changes (
  id bigint generated always as identity primary key,
  center_id uuid not null references public.centers (id),
  attendance_id uuid not null,
  business_date date not null,
  old_status public.attendance_status not null,
  new_status public.attendance_status not null,
  reason text not null,
  changed_by uuid,
  changed_at timestamptz not null default now()
);
create index attendance_changes_idx on public.attendance_changes (center_id, attendance_id, id);
create trigger attendance_changes_immutable before update or delete on public.attendance_changes
  for each row execute function private.forbid_change();

create function private.guard_attendance() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if tg_op = 'DELETE' or
     to_jsonb(new) - '{status,coverage,subscription_id,change_reason,updated_at,updated_by}'::text[]
     <> to_jsonb(old) - '{status,coverage,subscription_id,change_reason,updated_at,updated_by}'::text[] then
    raise exception 'attendance can only be corrected' using errcode = 'PT403';
  end if;
  new.updated_at := now();
  new.updated_by := (select auth.uid());
  if new.status <> old.status then
    if new.change_reason is null then
      raise exception 'a reason is required' using errcode = 'PT422';
    end if;
    insert into public.attendance_changes (center_id, attendance_id, business_date, old_status, new_status, reason, changed_by)
    values (new.center_id, new.id, new.business_date, old.status, new.status, new.change_reason, new.updated_by);
  end if;
  return new;
end $$;
revoke all on function private.guard_attendance() from public;
create trigger attendance_guard before update or delete on public.attendance
  for each row execute function private.guard_attendance();

-- ---------------------------------------------------------------------------
-- Exams and grades
-- ---------------------------------------------------------------------------
create table public.exams (
  id uuid primary key default gen_random_uuid(),
  center_id uuid not null,
  subject_id uuid not null,
  group_id uuid,
  title text not null check (char_length(btrim(title)) between 2 and 80),
  max_score numeric(6, 2) not null check (max_score > 0),
  held_on date not null,
  published_at timestamptz, -- students see results only after this
  created_by uuid,
  created_at timestamptz not null default now(),
  updated_by uuid,
  updated_at timestamptz not null default now(),
  deleted_at timestamptz,
  unique (center_id, id),
  foreign key (center_id, subject_id) references public.subjects (center_id, id),
  foreign key (center_id, subject_id, group_id) references public.subject_groups (center_id, subject_id, id)
);
create index exams_subject_idx on public.exams (center_id, subject_id, group_id);
create index exams_date_idx on public.exams (center_id, held_on desc, id);

create table public.exam_results (
  exam_id uuid not null,
  student_id uuid not null,
  center_id uuid not null,
  score numeric(6, 2) check (score >= 0), -- null: did not sit the exam
  entered_by uuid,
  entered_at timestamptz not null default now(),
  updated_by uuid,
  updated_at timestamptz not null default now(),
  primary key (exam_id, student_id),
  foreign key (center_id, exam_id) references public.exams (center_id, id),
  foreign key (center_id, student_id) references public.students (center_id, id)
);
create index exam_results_exam_idx on public.exam_results (center_id, exam_id);
create index exam_results_student_idx on public.exam_results (center_id, student_id);

create function private.guard_exam_result() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  -- Shared lock: max_score cannot be lowered while a grade is being written.
  perform 1 from public.exams e where e.id = new.exam_id and e.max_score >= coalesce(new.score, 0) for share;
  if not found then raise exception 'score is above the maximum' using errcode = 'PT422'; end if;
  if tg_op = 'UPDATE' then
    new.updated_at := now();
    new.updated_by := (select auth.uid());
    if new.score is distinct from old.score then
      perform private.write_audit(new.center_id, 'exam.grade_change', 'exam', new.exam_id::text,
        jsonb_build_object('student', new.student_id, 'from', old.score, 'to', new.score));
    end if;
  end if;
  return new;
end $$;
revoke all on function private.guard_exam_result() from public;
create trigger exam_results_guard before insert or update on public.exam_results
  for each row execute function private.guard_exam_result();

create function private.guard_exam() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.max_score < old.max_score and exists (
       select 1 from public.exam_results r where r.exam_id = new.id and r.score > new.max_score) then
    raise exception 'some grades are above this maximum' using errcode = 'PT409';
  end if;
  return new;
end $$;
revoke all on function private.guard_exam() from public;
create trigger exams_guard before update on public.exams for each row execute function private.guard_exam();
create trigger exams_touch before update on public.exams for each row execute function private.touch_updated();

create table public.teacher_notes (
  id uuid primary key default gen_random_uuid(),
  center_id uuid not null,
  student_id uuid not null,
  subject_id uuid not null,
  teacher_user_id uuid not null,
  body text not null check (char_length(btrim(body)) between 2 and 1000),
  in_guardian_report boolean not null default false,
  visible_to_student boolean not null default false,
  created_at timestamptz not null default now(),
  updated_by uuid,
  updated_at timestamptz not null default now(),
  deleted_at timestamptz,
  foreign key (center_id, student_id) references public.students (center_id, id),
  foreign key (center_id, subject_id) references public.subjects (center_id, id),
  foreign key (center_id, teacher_user_id) references public.center_members (center_id, user_id)
);
create index teacher_notes_student_idx on public.teacher_notes (center_id, student_id, created_at desc);
create index teacher_notes_teacher_idx on public.teacher_notes (center_id, teacher_user_id, created_at desc);
create index teacher_notes_subject_idx on public.teacher_notes (center_id, subject_id);
create trigger teacher_notes_touch before update on public.teacher_notes
  for each row execute function private.touch_updated();

-- ---------------------------------------------------------------------------
-- Partitions. Attendance also gets last month: a phone may sync late.
-- ---------------------------------------------------------------------------
create or replace function private.ensure_monthly_partitions(p_parent text, p_months_ahead integer)
returns void
language plpgsql security definer set search_path = '' as $$
declare
  m date;
  part text;
begin
  if p_parent not in ('audit_log', 'attendance', 'notification_outbox') then
    raise exception 'unsupported parent %', p_parent;
  end if;
  for i in (case p_parent when 'attendance' then -1 else 0 end)..greatest(p_months_ahead, 0) loop
    m := (date_trunc('month', now() at time zone 'UTC') + make_interval(months => i))::date;
    part := format('%s_y%sm%s', p_parent, to_char(m, 'YYYY'), to_char(m, 'MM'));
    if to_regclass(format('private.%I', part)) is null then
      if p_parent = 'attendance' then -- partitioned by date
        execute format('create table private.%I partition of public.%I for values from (%L) to (%L)',
          part, p_parent, m, (m + interval '1 month')::date);
      else
        execute format('create table private.%I partition of public.%I for values from (%L) to (%L)',
          part, p_parent, m::timestamptz, (m + interval '1 month')::timestamptz);
      end if;
    end if;
  end loop;
end $$;
select private.ensure_monthly_partitions('attendance', 3);

-- ---------------------------------------------------------------------------
-- RLS (read only)
-- ---------------------------------------------------------------------------
-- Published exams the calling student has a result in (also after he leaves the subject).
create function private.my_published_exam_ids() returns setof uuid
language sql stable security definer set search_path = '' as $$
  select r.exam_id from public.exam_results r
  join public.exams e on e.id = r.exam_id and e.published_at is not null and e.deleted_at is null
  where r.student_id = (select private.my_student_id())
$$;
create function private.my_teaching_exam_ids() returns setof uuid
language sql stable security definer set search_path = '' as $$
  select e.id from public.exams e where e.subject_id in (select private.my_teaching_subject_ids())
$$;
revoke all on function private.my_published_exam_ids() from public;
revoke all on function private.my_teaching_exam_ids() from public;
grant execute on function private.my_published_exam_ids() to authenticated;
grant execute on function private.my_teaching_exam_ids() to authenticated;

do $$
declare t text;
begin
  foreach t in array array['subject_groups', 'schedule_slots', 'class_sessions', 'attendance', 'attendance_changes',
                           'exams', 'exam_results', 'teacher_notes'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('alter table public.%I force row level security', t);
    if t <> 'attendance' then
      execute format('grant select on public.%I to authenticated', t);
    end if;
  end loop;
end $$;
-- coverage and subscription_id are finance: never readable by teachers, so not
-- granted at all; permitted staff get them from the attendance RPCs.
grant select (id, center_id, session_id, business_date, subject_id, student_id, status, method, other_group,
              recorded_at, recorded_by, created_at, updated_at) on public.attendance to authenticated;
revoke delete, truncate on public.attendance from service_role;
revoke update, delete, truncate on public.attendance_changes from service_role;

create policy subject_groups_select on public.subject_groups for select to authenticated using (
  center_id in (select private.my_staffed_center_ids())
  or subject_id in (select private.my_teaching_subject_ids())
  or subject_id in (select private.my_enrolled_subject_ids())
);
create policy schedule_slots_select on public.schedule_slots for select to authenticated using (
  center_id in (select private.my_staffed_center_ids())
  or subject_id in (select private.my_teaching_subject_ids())
  or subject_id in (select private.my_enrolled_subject_ids())
);
create policy class_sessions_select on public.class_sessions for select to authenticated using (
  center_id in (select private.my_staffed_center_ids())
  or subject_id in (select private.my_teaching_subject_ids())
  or subject_id in (select private.my_enrolled_subject_ids())
);
create policy attendance_select on public.attendance for select to authenticated using (
  center_id in (select private.centers_with_permission('attendance.record'))
  or center_id in (select private.centers_with_permission('attendance.edit'))
  or center_id in (select private.centers_with_permission('reports.view'))
  or subject_id in (select private.my_teaching_subject_ids())
  or student_id = (select private.my_student_id())
);
create policy attendance_changes_select on public.attendance_changes for select to authenticated using (
  center_id in (select private.centers_with_permission('attendance.edit'))
);
create policy exams_select on public.exams for select to authenticated using (
  center_id in (select private.centers_with_permission('exams.manage'))
  or center_id in (select private.centers_with_permission('reports.view'))
  or subject_id in (select private.my_teaching_subject_ids())
  or id in (select private.my_published_exam_ids())
);
create policy exam_results_select on public.exam_results for select to authenticated using (
  center_id in (select private.centers_with_permission('exams.manage'))
  or center_id in (select private.centers_with_permission('reports.view'))
  or exam_id in (select private.my_teaching_exam_ids())
  or (student_id = (select private.my_student_id()) and exam_id in (select private.my_published_exam_ids()))
);
create policy teacher_notes_select on public.teacher_notes for select to authenticated using (
  center_id in (select private.centers_with_permission('guardians.manage'))
  or center_id in (select private.centers_with_permission('reports.view'))
  or (teacher_user_id = (select private.my_teacher_id()) and center_id in (select private.my_member_center_ids()))
  or (student_id = (select private.my_student_id()) and visible_to_student and deleted_at is null)
);
