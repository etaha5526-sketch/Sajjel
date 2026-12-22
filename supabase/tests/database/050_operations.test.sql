-- Groups, sessions, attendance, exams, notes, messaging, stats, platform
-- billing, AI-call tables: who reads what, integrity rules, immutability.
begin;
set search_path = public, extensions;
select no_plan();
select tests.seed_world();
select tests.as_postgres();

create function tests.put(p_key text, p_id uuid) returns uuid
language sql security definer as $$ insert into tests.fx values (p_key, p_id) returning id $$;
create function tests.visible(p_table text) returns bigint language plpgsql as $$
declare n bigint; begin execute format('select count(1) from public.%I', p_table) into n; return n; end $$;
grant execute on all functions in schema tests to anon, authenticated, service_role;

-- One staff member of center A per permission; center B staff holds them all.
create temp table perms as select p from unnest(enum_range(null::public.staff_permission)) p where p <> 'students.reset_password';
grant select on perms to authenticated;
select tests.create_user('s:' || p) from perms;
insert into public.accounts (user_id, kind, username, display_name)
select tests.id('s:' || p), 'center_staff', 'x.' || p, 'Staff ' || p from perms;
insert into public.center_members (center_id, user_id, role) select tests.id('A'), tests.id('s:' || p), 'center_staff' from perms;
insert into public.staff_permissions (center_id, user_id, permission) select tests.id('A'), tests.id('s:' || p), p from perms;
insert into public.staff_permissions (center_id, user_id, permission) select tests.id('B'), tests.id('staffB1'), p from perms on conflict do nothing;

-- ================================================================= fixtures (center A)
-- phy is taught by teacherT, art by nobody. SA studies phy; SA2 studies nothing.
insert into public.students (id, center_id, student_number, full_name)
values (tests.put('SA2', gen_random_uuid()), tests.id('A'), 1002, 'Student SA2');
insert into public.subjects (id, center_id, name, teacher_user_id) values
  (tests.put('phy', gen_random_uuid()), tests.id('A'), 'Physics', tests.id('teacherT')),
  (tests.put('art', gen_random_uuid()), tests.id('A'), 'Art', null),
  (tests.put('phyB', gen_random_uuid()), tests.id('B'), 'Physics', null);
insert into public.subject_groups (id, center_id, subject_id, name) values
  (tests.put('gSat', gen_random_uuid()), tests.id('A'), tests.id('phy'), 'Saturday'),
  (tests.put('gArt', gen_random_uuid()), tests.id('A'), tests.id('art'), 'Art group');
insert into public.schedule_slots (center_id, subject_id, group_id, weekday, starts_at, duration_minutes)
values (tests.id('A'), tests.id('phy'), tests.id('gSat'), 6, '16:00', 90);
insert into public.enrollments (center_id, student_id, subject_id, group_id)
values (tests.id('A'), tests.id('SA'), tests.id('phy'), tests.id('gSat'));
insert into public.class_sessions (id, center_id, subject_id, group_id, teacher_user_id, starts_at, ends_at)
values (tests.put('ses', gen_random_uuid()), tests.id('A'), tests.id('phy'), tests.id('gSat'), tests.id('teacherT'), now(), now() + interval '90 min');
insert into public.attendance (id, center_id, session_id, business_date, subject_id, student_id, status, method, recorded_at)
select tests.put('att', gen_random_uuid()), s.center_id, s.id, s.business_date, s.subject_id, tests.id('SA'), 'present', 'scan', now()
from public.class_sessions s where s.id = tests.id('ses');

-- ======================================================= integrity rules
select is((select business_date from public.class_sessions where id = tests.id('ses')), private.center_today(tests.id('A')), 'session date follows the center timezone');
select throws_ok($$insert into public.class_sessions (center_id, subject_id, group_id, starts_at, ends_at)
  values (tests.id('A'), tests.id('phy'), tests.id('gSat'), now(), now() + interval '1 hour')$$, '23505', null, 'the same session cannot be created twice');
select throws_ok($$insert into public.class_sessions (center_id, subject_id, group_id, starts_at, ends_at)
  values (tests.id('A'), tests.id('phy'), tests.id('gArt'), now(), now() + interval '1 hour')$$, '23503', null, 'a group of another subject is refused');
select throws_ok($$update public.enrollments set group_id = tests.id('gArt') where student_id = tests.id('SA')$$, '23503', null, 'enrollment: a group of another subject is refused');
select throws_ok($$insert into public.attendance (center_id, session_id, business_date, subject_id, student_id, status, method, recorded_at)
  select center_id, id, business_date, subject_id, tests.id('SA'), 'present', 'typed', now() from public.class_sessions where id = tests.id('ses')$$,
  '23505', null, 'a student is recorded once per session');
select throws_ok($$insert into public.attendance (center_id, session_id, business_date, subject_id, student_id, status, method, recorded_at)
  select center_id, id, business_date - 1, subject_id, tests.id('SA'), 'present', 'typed', now() from public.class_sessions where id = tests.id('ses')$$,
  '23503', null, '... even with another date');
select throws_ok($$insert into public.attendance (center_id, session_id, business_date, subject_id, student_id, status, method, recorded_at)
  select center_id, id, business_date, subject_id, tests.id('SB'), 'present', 'typed', now() from public.class_sessions where id = tests.id('ses')$$,
  '23503', null, 'a student of another center is refused');
select throws_ok($$update public.class_sessions set starts_at = starts_at + interval '2 days', ends_at = ends_at + interval '2 days' where id = tests.id('ses')$$,
  '23503', null, 'a session with attendance cannot move to another day');
select throws_ok('delete from public.attendance', 'PT403', null, 'attendance cannot be deleted');
select throws_ok($$update public.attendance set student_id = tests.id('SA2')$$, 'PT403', null, 'attendance cannot be moved to another student');
select throws_ok($$update public.attendance set status = 'void'$$, 'PT422', null, 'a correction needs a reason');
select lives_ok($$update public.attendance set status = 'absent', change_reason = 'scanned by mistake'$$, 'correction with a reason');
select results_eq('select old_status, new_status, reason from public.attendance_changes',
  $$values ('present'::public.attendance_status, 'absent'::public.attendance_status, 'scanned by mistake')$$, 'the change is kept in history');
select throws_ok('delete from public.attendance_changes', 'PT403', null, 'attendance history cannot be deleted');
select ok(to_regclass(format('private.attendance_y%sm%s', to_char(now() - interval '1 month', 'YYYY'), to_char(now() - interval '1 month', 'MM'))) is not null,
  'last month has an attendance partition for late syncs');
select is((select count(*)::int from pg_inherits where inhparent = 'public.notification_outbox'::regclass), 4, 'outbox partitions exist');
select ok((select command like '%attendance%' and command like '%notification_outbox%' from cron.job where jobname = 'ensure-monthly-partitions'), 'the cron job covers every partitioned table');

-- Exams: E1 published, E2 not.
insert into public.exams (id, center_id, subject_id, title, max_score, held_on, published_at) values
  (tests.put('E1', gen_random_uuid()), tests.id('A'), tests.id('phy'), 'Exam 1', 50, current_date, now()),
  (tests.put('E2', gen_random_uuid()), tests.id('A'), tests.id('phy'), 'Exam 2', 50, current_date, null);
insert into public.exam_results (exam_id, student_id, center_id, score) values
  (tests.id('E1'), tests.id('SA'), tests.id('A'), 40), (tests.id('E2'), tests.id('SA'), tests.id('A'), 30), (tests.id('E1'), tests.id('SA2'), tests.id('A'), 20);
select throws_ok($$update public.exam_results set score = 51 where exam_id = tests.id('E1')$$, 'PT422', null, 'a score above the maximum is refused');
select throws_ok($$update public.exams set max_score = 39 where id = tests.id('E1')$$, 'PT409', null, 'the maximum cannot drop below a grade');
select lives_ok($$update public.exam_results set score = 41 where exam_id = tests.id('E1') and student_id = tests.id('SA')$$, 'grade edit');
select ok(exists (select 1 from public.audit_log where action = 'exam.grade_change' and (summary ->> 'from')::numeric = 40 and (summary ->> 'to')::numeric = 41), 'grade edits are audited');

insert into public.teacher_notes (center_id, student_id, subject_id, teacher_user_id, body, visible_to_student) values
  (tests.id('A'), tests.id('SA'), tests.id('phy'), tests.id('teacherT'), 'Private note', false),
  (tests.id('A'), tests.id('SA'), tests.id('phy'), tests.id('teacherT'), 'Good work', true);

-- Messaging
insert into public.guardian_contacts (id, center_id, student_id, full_name, phone) values (tests.put('g', gen_random_uuid()), tests.id('A'), tests.id('SA'), 'Guardian', '01000000011');
insert into public.message_templates (kind, provider_name, body) values ('absence_alert', 'absence_v1', 'x');
insert into public.notification_outbox (center_id, student_id, guardian_contact_id, kind) values (tests.id('A'), tests.id('SA'), tests.id('g'), 'absence_alert');
insert into public.ai_call_jobs (id, center_id, student_id, guardian_contact_id) values (tests.put('job', gen_random_uuid()), tests.id('A'), tests.id('SA'), tests.id('g'));
insert into public.ai_call_summaries (job_id, center_id, summary) values (tests.id('job'), tests.id('A'), 'x');

-- Stats and month close
insert into public.center_daily_stats (center_id, business_date) values (tests.id('A'), current_date);
insert into public.subject_daily_stats (center_id, business_date, subject_id) values (tests.id('A'), current_date, tests.id('phy'));
select throws_ok($$insert into public.teacher_monthly_stats (center_id, month, teacher_user_id, gross_piasters) values (tests.id('A'), '2026-01-01', tests.id('teacherT'), 5)$$,
  '23514', null, 'stats must balance');
insert into public.teacher_monthly_stats (center_id, month, teacher_user_id, gross_piasters, teacher_piasters, center_piasters)
values (tests.id('A'), '2026-01-01', tests.id('teacherT'), 10, 6, 4);
select throws_ok($$insert into public.monthly_closings (center_id, month, closed_by) values (tests.id('A'), date_trunc('month', private.center_today(tests.id('A')))::date, tests.id('ownerA'))$$,
  'PT409', null, 'the current month cannot be closed');
insert into public.teacher_subject_monthly_stats (center_id, month, teacher_user_id, subject_id, gross_piasters, teacher_piasters, center_piasters)
select center_id, '2026-01-01', tests.id('teacherT'), id, 10, 6, 4 from public.subjects where center_id = tests.id('A') order by subjects.id limit 1;
insert into public.monthly_closings (center_id, month, closed_by) values (tests.id('A'), '2026-01-01', tests.id('ownerA'));
select throws_ok('update public.teacher_subject_monthly_stats set unpaid_piasters = 1', 'PT409', null, 'so are the figures per subject');
select throws_ok('update public.teacher_monthly_stats set paid_out_piasters = 1', 'PT409', null, 'stats of a closed month are frozen');
select throws_ok('delete from public.teacher_monthly_stats', 'PT409', null, '... and cannot be deleted');
select throws_ok($$insert into public.teacher_monthly_stats (center_id, month, teacher_user_id) values (tests.id('A'), '2026-01-01', tests.id('teacherT2'))$$, 'PT409', null, '... or added to');
select throws_ok('delete from public.monthly_closings', 'PT403', null, 'a close cannot be undone');

-- Platform billing: 10.00 up to 1000 subscriptions, 8.00 for those after.
insert into public.platform_plans (id, name) values (tests.put('plan', gen_random_uuid()), 'Standard');
insert into public.platform_plan_versions (id, plan_id) values (tests.put('planV', gen_random_uuid()), tests.id('plan'));
insert into public.platform_plan_tiers (plan_version_id, above, unit_piasters) values (tests.id('planV'), 0, 1000), (tests.id('planV'), 1000, 800);
select results_eq($$select c, private.tiered_amount(tests.id('planV'), c) from unnest(array[0, 1, 1000, 1001, 1200]) c$$,
  $$values (0, 0::bigint), (1, 1000::bigint), (1000, 1000000::bigint), (1001, 1000800::bigint), (1200, 1160000::bigint)$$,
  'tier discount applies only to the extra subscriptions');
insert into public.center_plans (center_id, plan_id) values (tests.id('A'), tests.id('plan'));
insert into public.billing_usage (center_id, month, student_id, subject_id) values (tests.id('A'), '2026-01-01', tests.id('SA'), tests.id('phy'));
select throws_ok($$insert into public.billing_usage (center_id, month, student_id, subject_id) values (tests.id('A'), '2026-01-01', tests.id('SA'), tests.id('phy'))$$,
  '23505', null, 'a student and subject pair is billed once a month');
insert into public.platform_invoices (id, center_id, month, invoice_seq, plan_version_id, subscriptions_count, subscriptions_piasters, total_piasters, due_on)
values (tests.put('inv', gen_random_uuid()), tests.id('A'), '2026-01-01', 1, tests.id('planV'), 1, 1000, 1000, '2026-02-10');
select throws_ok($$insert into public.platform_invoices (center_id, month, invoice_seq, plan_version_id, subscriptions_count, subscriptions_piasters, total_piasters, due_on)
  values (tests.id('A'), '2026-01-01', 2, tests.id('planV'), 1, 1000, 1000, '2026-02-10')$$, '23505', null, 'one invoice per center and month');
select throws_ok($$insert into public.platform_invoices (center_id, month, invoice_seq, plan_version_id, subscriptions_count, subscriptions_piasters, total_piasters, due_on)
  values (tests.id('B'), '2026-01-01', 2, tests.id('planV'), 1, 1000, 999, '2026-02-10')$$, '23514', null, 'an invoice total must add up');
insert into public.platform_invoice_payments (center_id, invoice_id, amount_piasters, method, request_id, recorded_by)
values (tests.id('A'), tests.id('inv'), 1000, 'bank', gen_random_uuid(), tests.id('admin'));
select throws_ok('update public.' || t || ' set center_id = center_id', 'PT403', null, 'immutable: ' || t)
from unnest(array['billing_usage', 'platform_invoices', 'platform_invoice_payments', 'center_plans']) t;
select throws_ok('update public.platform_plan_tiers set unit_piasters = 1', 'PT403', null, 'immutable: platform_plan_tiers');

-- Notifications: the owner changes the teacher's terms.
select tests.as_user('ownerA');
select public.set_teacher_agreement(tests.id('teacherT'), 5000);
select tests.as_user('teacherT');
select results_eq('select kind, read_at is null from public.user_notifications', $$values ('agreement_changed'::public.user_notification_kind, true)$$, 'the teacher is told his terms changed');
select tests.as_user('teacherT2');
select public.mark_notifications_read(9223372036854775807);
select tests.as_user('teacherT');
select ok((select read_at is null from public.user_notifications), 'nobody else can mark it read');
select public.mark_notifications_read((select max(id) from public.user_notifications));
select ok((select read_at is not null from public.user_notifications), 'he marks it read');

-- ======================================================= read matrix
-- rows seen: who may read (staff permissions), teacher T, student SA, admin.
select tests.as_postgres();
create temp table m (t text, staff public.staff_permission[], all_staff boolean, teacher int, student int, admin int);
insert into m values
  ('subject_groups',            null,                                              true,  1, 1, 0),
  ('schedule_slots',            null,                                              true,  1, 1, 0),
  ('class_sessions',            null,                                              true,  1, 1, 0),
  ('attendance',                '{attendance.record,attendance.edit,reports.view}', false, 1, 1, 0),
  ('attendance_changes',        '{attendance.edit}',                               false, 0, 0, 0),
  ('exams',                     '{exams.manage,reports.view}',                     false, 2, 0, 0),
  ('exam_results',              '{exams.manage,reports.view}',                     false, 3, 0, 0),
  ('exam_grade_changes',        '{exams.manage,reports.view}',                     false, 1, 0, 0),
  ('teacher_notes',             '{guardians.manage,reports.view}',                 false, 2, 0, 0),
  ('user_notifications',        '{}',                                              false, 1, 0, 0),
  ('message_templates',         '{guardians.manage}',                              false, 0, 0, 1),
  ('notification_outbox',       '{guardians.manage}',                              false, 0, 0, 0),
  ('center_daily_stats',        '{reports.view}',                                  false, 0, 0, 0),
  ('subject_daily_stats',       '{reports.view}',                                  false, 1, 0, 0),
  ('teacher_monthly_stats',     '{accounting.view}',                               false, 0, 0, 0),
  ('teacher_subject_monthly_stats', '{accounting.view}',                           false, 0, 0, 0),
  ('monthly_closings',          '{accounting.view}',                               false, 0, 0, 0),
  ('platform_plans',            '{}',                                              false, 0, 0, 1),
  ('platform_plan_versions',    '{}',                                              false, 0, 0, 1),
  ('platform_plan_tiers',       '{}',                                              false, 0, 0, 2),
  ('center_plans',              '{}',                                              false, 0, 0, 1),
  ('billing_usage',             '{}',                                              false, 0, 0, 0),
  ('platform_invoices',         '{}',                                              false, 0, 0, 1),
  ('platform_invoice_payments', '{}',                                              false, 0, 0, 1),
  ('ai_call_jobs',              '{guardians.manage}',                              false, 0, 0, 0),
  ('ai_call_summaries',         '{guardians.manage}',                              false, 0, 0, 0);
grant select on m to authenticated;

select ok(not has_table_privilege('authenticated', 'public.' || t, 'INSERT,UPDATE,DELETE,TRUNCATE')
      and not has_any_column_privilege('authenticated', 'public.' || t, 'INSERT,UPDATE')
      and not has_any_column_privilege('anon', 'public.' || t, 'SELECT,INSERT,UPDATE'), 'no direct writes, nothing for anon: ' || t) from m;
select ok(not has_table_privilege('service_role', 'public.' || t, 'UPDATE,DELETE,TRUNCATE'), 'service role cannot rewrite: ' || t)
from unnest(array['attendance_changes', 'exam_grade_changes', 'monthly_closings', 'platform_plan_versions', 'platform_plan_tiers', 'center_plans',
                  'billing_usage', 'platform_invoices', 'platform_invoice_payments']) t;
select ok(not has_table_privilege('service_role', 'public.attendance', 'DELETE,TRUNCATE'), 'service role cannot delete attendance');

select tests.as_user('teacherT');
select is(tests.visible(t), teacher::bigint, 'teacher: ' || t) from m;
select tests.as_user('teacherT2');
select is(tests.visible(t), 0::bigint, 'teacher outside the center: ' || t) from m;
select tests.as_user('studentSA');
select is(tests.visible(t), student::bigint, 'student: ' || t) from m;
select results_eq($$select e ->> 'title', (e ->> 'score')::numeric from jsonb_array_elements(public.student_exams() -> 'exams') e$$, $$values ('Exam 1', 41::numeric)$$, 'student: only his own published grade');
select results_eq('select body, in_guardian_report from public.student_notes()', $$values ('Good work', null::boolean)$$, 'student: only the note shown to him');
select tests.as_user('studentSB');
select is(tests.visible(t), 0::bigint, 'student of center B: ' || t) from m;
select tests.as_user('admin', 'aal2');
select is(tests.visible(t), admin::bigint, 'admin: ' || t) from m;
select tests.as_user('admin');
select is(tests.visible(t), 0::bigint, 'admin without MFA: ' || t) from m;
-- Center B: everything of A is invisible. message_templates is shared configuration.
select tests.as_user('ownerB');
select is(tests.visible(t), 0::bigint, 'owner of center B: ' || t) from m where t <> 'message_templates';
select tests.as_user('staffB1');
select is(tests.visible(t), 0::bigint, 'center B staff with every permission: ' || t) from m where t <> 'message_templates';
select tests.as_user('ownerA');
select ok(tests.visible(t) > 0, 'owner: ' || t) from m
where t not in ('user_notifications', 'platform_plans', 'platform_plan_versions', 'platform_plan_tiers', 'center_plans');
select is(tests.visible(t), 0::bigint, 'owner: not ' || t) from m
where t in ('user_notifications', 'platform_plans', 'platform_plan_versions', 'platform_plan_tiers', 'center_plans');

-- Every staff permission alone, against every table (14 x 23).
select tests.as_postgres();
create function tests.staff_mismatches(p public.staff_permission) returns text language plpgsql as $$
begin
  perform tests.as_user('s:' || p);
  return (select string_agg(m.t, ', ') from m where (tests.visible(m.t) > 0) <> (m.all_staff or p = any (m.staff)));
end $$;
grant execute on function tests.staff_mismatches(public.staff_permission) to authenticated;
select is(tests.staff_mismatches(p), null, 'staff with only ' || p || ' reads exactly what the matrix says') from perms;

-- What paid for a session is finance.
select tests.as_user('teacherT');
select throws_ok('select coverage from public.attendance', '42501', null, 'teacher: cannot read what paid for attendance');
select throws_ok('select subscription_id from public.attendance', '42501', null, 'teacher: cannot read the subscription');

-- ======================================================= settings
select tests.as_user('ownerA');
select is(tests.rows_affected($$update public.centers set absence_consumes_session = true, ending_alert_days = 3 where id = tests.id('A')$$), 1, 'owner: changes his center settings');
select is(tests.rows_affected($$update public.centers set absence_consumes_session = true where id = tests.id('B')$$), 0, 'owner: not another center');
select tests.as_user('s:catalog.manage');
select is(tests.rows_affected($$update public.centers set absence_consumes_session = false where id = tests.id('A')$$), 0, 'staff: cannot change settings');
select tests.as_postgres();
select ok((select (summary ->> 'absence_consumes_session')::boolean from public.audit_log where action = 'center.update' order by id desc limit 1), 'the settings change is audited');

-- ======================================================= Who may call
select tests.as_postgres();
create temp table calls (who text, attendance text, report text);
insert into calls values
  ('ownerA', 'PT422', 'ok'), ('s:attendance.record', 'PT422', 'PT403'), ('s:accounting.view', 'PT403', 'ok'),
  ('s:attendance.edit', 'PT403', 'PT403'), ('teacherT', 'PT422', 'ok'), ('teacherT2', 'PT403', 'PT403'),
  ('studentSA', 'PT403', 'PT403'), ('ownerB', 'PT403', 'PT403'), ('staffB1', 'PT403', 'PT403'), ('admin', 'PT403', 'PT403');
grant select on calls to authenticated;
create function tests.code_of(p_who text, p_sql text) returns text language plpgsql as $$
begin
  perform tests.as_user(p_who);
  execute p_sql;
  return 'ok';
exception when others then return sqlstate; end $$;
grant execute on function tests.code_of(text, text) to authenticated;
select is(tests.code_of(who, $$select public.sync_attendance(tests.id('A'), '[{}]')$$), attendance, 'sync_attendance: ' || who) from calls;
select is(tests.code_of(who, $$select public.calc_report(tests.id('A'), tests.id('teacherT'), current_date, current_date)$$), report, 'calc_report: ' || who) from calls;
select is(tests.code_of('teacherT', $$select public.calc_report(tests.id('A'), tests.id('teacherT2'), current_date, current_date)$$), 'PT403', 'calc_report: a teacher cannot ask about another');
select is(tests.code_of('ownerA', $$select public.calc_report(tests.id('A'), tests.id('teacherT2'), current_date, current_date)$$), 'PT404', 'calc_report: teacher of another center');
select is(tests.code_of('ownerA', $$select public.calc_report(tests.id('A'), tests.id('teacherT'), current_date, current_date - 1)$$), 'PT422', 'calc_report: bad period');
select is(tests.code_of('ownerA', $$select public.sync_attendance(tests.id('A'), '[]')$$), 'PT422', 'sync_attendance: empty batch');
select is(tests.code_of('ownerA', $$select public.sync_attendance(tests.id('A'), '{}')$$), 'PT422', 'sync_attendance: not an array');
select tests.as_postgres();
update public.centers set teachers_can_record_attendance = false where id = tests.id('A');
select is(tests.code_of('teacherT', $$select public.sync_attendance(tests.id('A'), '[{}]')$$), 'PT403', 'sync_attendance: teacher, when the center turned it off');

select * from finish();
rollback;
