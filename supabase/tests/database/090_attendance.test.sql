-- Attendance online (step 10): sessions, consumption priority, corrections,
-- closing, sheets, and who may do and see what.
begin;
select * from no_plan();
select tests.seed_world();
create function tests.err(p_who text, p_sql text) returns text language plpgsql as $$
begin
  if p_who = 'anon' then perform tests.as_anon(); else perform tests.as_user(p_who, 'aal2'); end if;
  execute p_sql;
  perform tests.as_postgres();
  return 'ok';
exception when others then perform tests.as_postgres(); return sqlstate; end $$;
create function tests.keep(p_key text, p_id uuid) returns void language sql security definer as
  $$insert into tests.fx values (p_key, p_id)$$;
-- Records one student and returns the answer.
create function tests.rec(p_who text, p_session text, p_student text, p_let_in boolean default false,
                          p_pay public.payment_method default null, p_event uuid default gen_random_uuid(), p_reason text default null)
returns jsonb language plpgsql as $$
declare j jsonb;
begin
  perform tests.as_user(p_who);
  j := public.record_attendance(tests.id(p_session), p_event, p_student_id => tests.id(p_student), p_method => 'manual',
                                p_let_in => p_let_in, p_pay_method => p_pay, p_reason => p_reason);
  perform tests.as_postgres();
  return j;
end $$;
create function tests.used(p_student text, p_kind text) returns integer language sql security definer as $$
  select sum(sessions_used)::integer from public.subscriptions where student_id = tests.id(p_student) and kind::text = p_kind $$;

grant execute on all functions in schema tests to public;

insert into public.staff_permissions (center_id, user_id, permission) values
  (tests.id('A'), tests.id('staffA3'), 'attendance.record'),
  (tests.id('A'), tests.id('staffA1'), 'attendance.edit');

select tests.as_user('ownerA');
select tests.keep('phys', public.save_subject('Physics', 'G3', tests.id('teacherT')));
select tests.keep('chem', public.save_subject('Chemistry', 'G3', null));
select tests.keep('g1', public.save_subject_group(tests.id('phys'), 'One'));
select tests.keep('g2', public.save_subject_group(tests.id('phys'), 'Two'));
select tests.keep('pMonth', public.set_subject_price(tests.id('phys'), 'monthly', 30000));
select tests.keep('pBundle', public.set_subject_price(tests.id('phys'), 'session_bundle', 20000, 3, 30));
select tests.keep('pOne', public.set_subject_price(tests.id('phys'), 'per_session', 5000));
select tests.keep('pChem', public.set_subject_price(tests.id('chem'), 'monthly', 10000));
select tests.keep('pkg', public.save_package('Both', 40000, 30, jsonb_build_array(
  jsonb_build_object('subject_id', tests.id('phys'), 'share_bp', 5000), jsonb_build_object('subject_id', tests.id('chem'), 'share_bp', 5000))));
select tests.keep('S' || n, (select student_id from public.register_student('Student ' || n, p_student_number => 2000 + n,
  p_enrollments => jsonb_build_array(jsonb_build_object('subject_id', tests.id('phys'), 'group_id', tests.id(case when n = 6 then 'g2' else 'g1' end))))))
from generate_series(1, 6) n;
select public.enroll_student(tests.id('S1'), tests.id('chem'));

-- Sessions from the timetable --------------------------------------------------
select tests.as_postgres();
insert into public.schedule_slots (center_id, subject_id, group_id, weekday, starts_at, duration_minutes, created_at)
select tests.id('A'), tests.id('phys'), tests.id('g1'), d, '12:00', 60, now() - interval '30 days' from generate_series(0, 6) d;
select is(tests.err(w, $$select * from public.session_day(tests.id('A'))$$), c, 'session_day: ' || w)
from (values ('anon', '42501'), ('ownerA', 'ok'), ('staffA3', 'ok'), ('staffA1', 'ok'), ('staffA2', 'PT403'), ('ownerB', 'PT403'),
             ('teacherT', 'ok'), ('teacherT2', 'PT403'), ('studentSA', 'PT403'), ('admin', 'PT403')) x (w, c);
select tests.as_user('ownerA');
select is((select count(*)::int from public.session_day(tests.id('A'))), 1, 'only today is created, once');
select results_eq($$select subject, group_name, teacher, expected, present, absent, can_record,
                           (starts_at at time zone 'Africa/Cairo')::time from public.session_day(tests.id('A'))$$,
  $$values ('Physics', 'One', 'Teacher T', 5, 0, 0, true, '12:00'::time)$$, 'one row says everything');
select tests.keep('slot', (select session_id from public.session_day(tests.id('A'))));
select throws_ok($$select public.cancel_session(tests.id('slot'), 'x')$$, 'PT422', null, 'cancelling needs a reason');
select lives_ok($$select public.cancel_session(tests.id('slot'), 'holiday')$$, 'cancel');
select is((select array_agg(status::text) from public.session_day(tests.id('A'))), array['cancelled'], 'a cancelled session is not created again');
select throws_ok($$select public.record_attendance(tests.id('slot'), gen_random_uuid(), p_student_id => tests.id('S1'))$$, 'PT409', null, 'cancelled: no recording');
select is((select can_record from public.session_day(tests.id('A'))), false, 'cancelled: nothing to record');

-- Extra sessions
select tests.keep('one', public.create_session(tests.id('phys'), now(), 60, tests.id('g1')));
select throws_ok($$select public.create_session(tests.id('phys'), now(), 90, tests.id('g1'))$$, 'PT409', null, 'the same session twice');
select throws_ok($$select public.create_session(tests.id('phys'), now(), 5)$$, 'PT422', null, 'too short');
select throws_ok($$select public.create_session(tests.id('phys'), now() + interval '90 days', 60)$$, 'PT422', null, 'too far ahead');
select throws_ok($$select public.create_session(tests.id('chem'), now(), 60, tests.id('g1'))$$, 'PT404', null, 'group of another subject');
select tests.keep('later', public.create_session(tests.id('phys'), now() + interval '2 days', 60, tests.id('g1')));
select throws_ok($$select public.record_attendance(tests.id('later'), gen_random_uuid(), p_student_id => tests.id('S1'))$$, 'PT422', null, 'a future session cannot be recorded');
select throws_ok($$select public.close_session(tests.id('later'))$$, 'PT422', null, 'nor closed');
select lives_ok($$select public.correct_attendance(tests.id('later'), tests.id('S1'), 'excused', 'mother called')$$, 'but an excuse can come early');
select tests.keep('two', public.create_session(tests.id('phys'), now() - interval '1 day', 60, tests.id('g1')));
select tests.keep('three', public.create_session(tests.id('phys'), now() - interval '2 days', 60));
select tests.keep('chem1', public.create_session(tests.id('chem'), now(), 60));
select tests.as_postgres();
update public.enrollments set created_at = now() - interval '10 days' where center_id = tests.id('A');

-- Who may record ---------------------------------------------------------------
select is(tests.err(w, $$select public.record_attendance(tests.id('one'), gen_random_uuid(), p_student_number => 77)$$), c, 'record: ' || w)
from (values ('anon', '42501'), ('ownerA', 'ok'), ('staffA3', 'ok'), ('staffA1', 'PT404'), ('staffA2', 'PT404'), ('ownerB', 'PT404'), ('staffB1', 'PT404'),
             ('teacherT', 'ok'), ('teacherT2', 'PT404'), ('studentSA', 'PT404'), ('admin', 'PT404')) x (w, c);
select is(tests.err('teacherT', $$select public.record_attendance(tests.id('chem1'), gen_random_uuid(), p_student_number => 2001)$$), 'PT404', 'teacher: not in another''s session');
select is(tests.err(w, sql), 'PT404', w || ' refused: ' || sql)
from unnest(array['staffA2', 'staffA1', 'ownerB', 'studentSA']) w,
     unnest(array[$$select public.close_session(tests.id('one'))$$, $$select public.reopen_session(tests.id('one'))$$,
                  $$select public.cancel_session(tests.id('one'), 'reason')$$, $$select public.create_session(tests.id('phys'), now(), 60)$$]) sql;
select is(tests.err(w, $$select public.correct_attendance(tests.id('one'), tests.id('S1'), 'absent', 'reason')$$), 'PT404', 'correct refused: ' || w)
from unnest(array['staffA2', 'ownerB', 'studentSA', 'teacherT2']) w;
select is(tests.err('ownerA', $$select public.record_attendance(tests.id('one'), gen_random_uuid())$$), 'PT422', 'says who');
select is(tests.err('ownerA', $$select public.record_attendance(tests.id('one'), gen_random_uuid(), p_student_id => tests.id('S1'), p_method => 'auto')$$), 'PT422', 'auto is the server''s');

-- Answers without a record
select is(tests.rec('ownerA', 'one', 'SB') ->> 'result', 'not_found', 'a student of another center is unknown');
select is(tests.rec('ownerA', 'one', 'SA'), jsonb_build_object('result', 'not_in_subject', 'student', jsonb_build_object('student_id', tests.id('SA'),
  'student_number', 1001, 'full_name', 'Student SA', 'grade', null)), 'staff see who it is');
select is(tests.rec('teacherT', 'one', 'SA'), '{"result": "not_in_subject"}'::jsonb, 'a teacher does not');
select is(tests.rec('teacherT', 'one', 'SB'), '{"result": "not_in_subject"}'::jsonb, 'and an unknown one looks the same');
select is(tests.rec('ownerA', 'chem1', 'S1') ->> 'result', 'no_subscription', 'no single price: refused (owner decision)');
select is(tests.rec('ownerA', 'chem1', 'S1', true) ->> 'result', 'no_subscription', 'even when let in');
select is(tests.rec('staffA3', 'one', 'S1') - 'student', '{"result": "must_pay", "price_piasters": 5000}'::jsonb, 'must pay: says how much');
select is_empty($$select 1 from public.attendance where status <> 'excused'$$, 'nothing was recorded so far');
select is_empty('select 1 from public.subscriptions', 'and nothing is owed');

-- Priority: package, own subscription, single session ---------------------------
select tests.as_user('ownerA');
select subscription_id from public.sell_subscription(tests.id('S1'), gen_random_uuid(), tests.id('pBundle'));
select subscription_id from public.sell_subscription(tests.id('S2'), gen_random_uuid(), tests.id('pBundle'));
select tests.as_postgres();
create temp table a (n int, j jsonb);
insert into a values (1, tests.rec('ownerA', 'one', 'S1'));
select is((select j - 'student' - 'at' from a where n = 1), jsonb_build_object('result', 'recorded', 'other_group', false, 'coverage', 'session_bundle',
  'sessions_left', 2, 'ends_on', private.center_today(tests.id('A')) + 29, 'ending', true, 'receipt_number', null, 'due_piasters', 20000), 'bundle: 2 left, ending');
select is(tests.rec('ownerA', 'one', 'S1') ->> 'result', 'already', 'twice is once');
select is(tests.used('S1', 'session_bundle'), 1, 'one session used');
select ok(not (tests.rec('staffA3', 'one', 'S1') ?| array['due_piasters', 'receipt_number']), 'no money without payments.collect');
select is((select array_agg(k order by k) from jsonb_object_keys(tests.rec('teacherT', 'one', 'S1')) k), array['at', 'other_group', 'result', 'student'], 'a teacher hears nothing about coverage');
select tests.as_user('ownerA');
select subscription_id from public.sell_subscription(tests.id('S2'), gen_random_uuid(), tests.id('pMonth'));
select subscription_id from public.sell_subscription(tests.id('S3'), gen_random_uuid(), tests.id('pMonth'));
select subscription_id from public.sell_subscription(tests.id('S3'), gen_random_uuid(), p_package_version_id =>
  (select id from public.package_versions where package_id = tests.id('pkg')));
select tests.as_postgres();
select is(tests.rec('ownerA', 'one', 'S2') ->> 'coverage', 'monthly', 'monthly before the bundle');
select is(tests.used('S2', 'session_bundle'), 0, 'the bundle is untouched');
select is(tests.rec('ownerA', 'one', 'S3') ->> 'coverage', 'package', 'package first');

-- By card and by number
select tests.as_user('staffA3');
select is((select public.record_attendance(tests.id('one'), gen_random_uuid(), p_card => 'CP1.' || 'zzzzzzzzzzzzzzzz') ->> 'result'), 'not_found', 'unknown card');
select tests.as_postgres();
select set_config('t.card', 'CP1.' || (select qr_token from public.students where id = tests.id('S1')), true);
select set_config('t.cardb', 'CP1.' || (select qr_token from public.students where id = tests.id('SB')), true);
select tests.as_user('staffA3');
select is(public.record_attendance(tests.id('one'), gen_random_uuid(), p_card => current_setting('t.card')) ->> 'result', 'already', 'by card');
select is(public.record_attendance(tests.id('one'), gen_random_uuid(), p_card => current_setting('t.cardb')) ->> 'result', 'not_found', 'another center''s card');
select is(public.record_attendance(tests.id('one'), gen_random_uuid(), p_student_number => 2001, p_method => 'typed') ->> 'result', 'already', 'by number');
select tests.as_postgres();

-- Debt and payment at the door ---------------------------------------------------
select is(tests.rec('staffA3', 'one', 'S4', true) ->> 'result', 'recorded', 'let in without paying');
select results_eq($$select kind::text, price_piasters, paid_piasters, sessions_used, starts_on = ends_on from public.subscriptions where student_id = tests.id('S4')$$,
  $$values ('per_session', 5000::bigint, 0::bigint, 1, true)$$, 'the price of the session is his debt');
select throws_ok($$select tests.rec('staffA3', 'one', 'S5', false, 'cash')$$, 'PT403', null, 'collecting needs payments.collect');
select tests.as_postgres();
select is_empty($$select 1 from public.attendance where student_id = tests.id('S5')$$, 'and the refusal records nothing');
select tests.keep('ev', gen_random_uuid());
insert into a values (5, tests.rec('ownerA', 'one', 'S5', false, 'cash', tests.id('ev')));
select is((select j ->> 'receipt_number' from a where n = 5), (select receipt_number from public.payments), 'paid at the door with a receipt');
select is((select (j ->> 'due_piasters')::int from a where n = 5), 0, 'nothing due');
select is(tests.rec('ownerA', 'one', 'S5', false, 'cash', tests.id('ev')) - 'at', (select j - 'at' from a where n = 5), 'a retry answers the same');
select is((select count(*)::int from public.payments), 1, 'and pays once');
select is(tests.rec('teacherT', 'one', 'S6') ->> 'result', 'recorded', 'a teacher''s scan is not stopped by money');
select is((select other_group from public.attendance where student_id = tests.id('S6')), true, 'came with another group');
select is((select price_piasters - paid_piasters from public.subscriptions where student_id = tests.id('S6')), 5000::bigint, 'the debt is written');

-- Undo and corrections -----------------------------------------------------------
select is(tests.err('staffA3', $$select public.correct_attendance(tests.id('one'), tests.id('S1'), 'void', 'mistake')$$), 'PT403', 'not somebody else''s record');
select is(tests.err('staffA3', $$select public.correct_attendance(tests.id('one'), tests.id('S4'), 'absent', 'mistake')$$), 'PT403', 'undo only means it never happened');
select is(tests.err('staffA3', $$select public.correct_attendance(tests.id('one'), tests.id('S4'), 'void', 'x')$$), 'PT422', 'undo needs a reason');
select is(tests.err('staffA3', $$select public.correct_attendance(tests.id('one'), tests.id('S4'), 'void', 'mistake')$$), 'ok', 'undo his own');
select is((select cancelled_at is not null from public.subscriptions where student_id = tests.id('S4')), true, 'the debt goes with it');
select is(tests.rec('staffA3', 'one', 'S4', true) ->> 'result', 'recorded', 'record again');
select is((select count(*)::int from public.subscriptions where student_id = tests.id('S4') and cancelled_at is null), 1, 'one live debt');
select tests.as_postgres();
alter table public.attendance disable trigger attendance_guard;
update public.attendance set created_at = now() - interval '11 minutes', updated_at = now() - interval '11 minutes' where student_id = tests.id('S4');
alter table public.attendance enable trigger attendance_guard;
select is(tests.err('staffA3', $$select public.correct_attendance(tests.id('one'), tests.id('S4'), 'void', 'too late')$$), 'PT403', 'after ten minutes: no');
select is(tests.err('staffA1', $$select public.correct_attendance(tests.id('one'), tests.id('S4'), 'void', 'wrong person')$$), 'ok', 'attendance.edit may');
select is(tests.err('ownerA', $$select public.correct_attendance(tests.id('one'), tests.id('S1'), 'void', 'wrong person')$$), 'ok', 'owner');
select is(tests.used('S1', 'session_bundle'), 0, 'the bundle session came back');
select is(tests.err('ownerA', $$select public.correct_attendance(tests.id('one'), tests.id('S5'), 'void', 'wrong person')$$), 'ok', 'a paid one');
select results_eq($$select sessions_used, paid_piasters, cancelled_at is null from public.subscriptions where student_id = tests.id('S5')$$,
  $$values (0, 5000::bigint, true)$$, 'the money stays for him');
select is(tests.rec('ownerA', 'one', 'S5') ->> 'coverage', 'per_session', 'and pays when he comes');
select is(tests.err('ownerA', $$select public.correct_attendance(tests.id('one'), tests.id('S5'), 'present', 'reason')$$), 'PT422', 'present is recorded, not corrected');
select is(tests.err('ownerA', $$select public.correct_attendance(tests.id('one'), tests.id('SA'), 'absent', 'reason')$$), 'PT404', 'not in the subject');
select is((select count(*)::int from public.audit_log where action = 'attendance.correct'), 5, 'every correction is audited');

-- Closing: absences --------------------------------------------------------------
select is(tests.err('ownerA', $$select public.cancel_session(tests.id('one'), 'no reason')$$), 'PT409', 'a session with attendance is not cancelled');
select tests.as_user('teacherT');
select is(public.close_session(tests.id('one')), 2, 'close: S1 and S4 are absent, S6 is not of this group');
select is(public.close_session(tests.id('one')), 2, 'closing twice changes nothing');
select tests.as_postgres();
select is((select coverage::text from public.attendance where student_id = tests.id('S1') and session_id = tests.id('one')), 'none', 'absence is free by default (A32)');
select is(tests.err('staffA3', $$select public.record_attendance(tests.id('one'), gen_random_uuid(), p_student_id => tests.id('S1'))$$), 'PT409', 'closed: no more scans');
select is(tests.err('ownerA', $$select public.record_attendance(tests.id('one'), gen_random_uuid(), p_student_id => tests.id('S1'))$$), 'PT422', 'an editor needs a reason');
select is(tests.rec('ownerA', 'one', 'S1', p_reason => 'was there') ->> 'result', 'recorded', 'and may then record');
select is(tests.err('staffA3', $$select public.reopen_session(tests.id('one'))$$), 'ok', 'reopen on the same day');
select is((select status::text from public.attendance where student_id = tests.id('S4') and session_id = tests.id('one')), 'void', 'absences are taken back');
select is((select status::text from public.attendance where student_id = tests.id('S1') and session_id = tests.id('one')), 'present', 'attendance is not');
select is(tests.err('ownerA', $$select public.correct_attendance(tests.id('one'), tests.id('S4'), 'excused', 'sick')$$), 'ok', 'excused');
select is(tests.err('ownerA', $$select public.close_session(tests.id('one'))$$), 'ok', 'close again');
select is((select status::text from public.attendance where student_id = tests.id('S4') and session_id = tests.id('one')), 'excused', 'an excuse survives closing');

-- Centers where an absence uses up a bundle session
update public.centers set absence_consumes_session = true where id = tests.id('A');
select is(tests.err('ownerA', $$select public.close_session(tests.id('two'))$$), 'ok', 'close yesterday''s');
select is(tests.used('S1', 'session_bundle'), 1, 'bundles bought today do not cover yesterday');
select tests.as_user('ownerA');
select tests.keep('four', public.create_session(tests.id('phys'), now() - interval '1 second', 60, tests.id('g1')));
select is(public.close_session(tests.id('four')), 5, 'nobody came');
select tests.as_postgres();
select is(tests.used('S1', 'session_bundle'), 2, 'the absence used a session');
select is(tests.used('S2', 'session_bundle'), 0, 'not when a monthly subscription covers him');
select is((select count(*)::int from public.subscriptions where student_id = tests.id('S4') and cancelled_at is null), 0, 'an absence is never a debt');
select is(tests.err('ownerA', $$select public.correct_attendance(tests.id('four'), tests.id('S1'), 'excused', 'sick')$$), 'ok', 'excuse');
select is(tests.used('S1', 'session_bundle'), 1, 'an excused absence gives it back');
select is(tests.err('ownerA', $$select public.correct_attendance(tests.id('four'), tests.id('S1'), 'absent', 'no paper')$$), 'ok', 'back to absent');
select is(tests.used('S1', 'session_bundle'), 2, 'uses it again');
select is(tests.rec('ownerA', 'four', 'S1', p_reason => 'was there') ->> 'coverage', 'session_bundle', 'present after an absence that already used one');
select is(tests.used('S1', 'session_bundle'), 2, 'is not counted twice');
select tests.as_user('ownerA');
select tests.keep('five', public.create_session(tests.id('phys'), now() - interval '2 second', 60, tests.id('g1')));
select tests.as_postgres();
select is((tests.rec('ownerA', 'five', 'S1') ->> 'sessions_left')::int, 0, 'the last one');
select tests.as_user('ownerA');
select tests.keep('six', public.create_session(tests.id('phys'), now() - interval '3 second', 60, tests.id('g1')));
select tests.as_postgres();
select is(tests.rec('ownerA', 'six', 'S1') ->> 'result', 'must_pay', 'then he pays per session');
select is(tests.err('staffA3', $$select public.reopen_session(tests.id('two'))$$), 'PT403', 'yesterday: only with attendance.edit');

-- Sheets -------------------------------------------------------------------------
select is(tests.err(w, $$select public.session_sheet(tests.id('one'))$$), c, 'session_sheet: ' || w)
from (values ('anon', '42501'), ('ownerA', 'ok'), ('staffA3', 'ok'), ('staffA1', 'ok'), ('staffA2', 'PT404'), ('ownerB', 'PT404'),
             ('teacherT', 'ok'), ('teacherT2', 'PT404'), ('studentSA', 'PT404')) x (w, c);
select is(tests.err('teacherT', $$select public.session_sheet(tests.id('chem1'))$$), 'PT404', 'teacher: not another''s sheet');
select tests.as_user('ownerA');
select results_eq($$select (x ->> 'student_number')::int, x ->> 'status', x ->> 'other_group', (x ->> 'unpaid_piasters')::int
                    from jsonb_array_elements(public.session_sheet(tests.id('one')) -> 'students') x$$,
  $$values (2001, 'present', null, 20000), (2002, 'present', null, 30000), (2003, 'present', null, 40000), (2004, 'excused', null, null),
           (2005, 'present', null, null), (2006, 'present', 'true', 5000)$$, 'expected and recorded, by number');
select is((select count(*)::int from jsonb_array_elements(public.session_sheet(tests.id('three')) -> 'students') x where x ->> 'status' is null), 6, 'whole subject, nobody recorded');
select tests.as_user('teacherT');
select ok(not exists (select 1 from jsonb_array_elements(public.session_sheet(tests.id('one')) -> 'students') x
                      where x ?| array['unpaid_piasters', 'subscription_id']), 'teacher: no money on the sheet');
select tests.as_user('staffA3');
select ok(not exists (select 1 from jsonb_array_elements(public.session_sheet(tests.id('one')) -> 'students') x
                      where x ?| array['unpaid_piasters', 'subscription_id']), 'staff without payments.collect: neither');

select tests.as_postgres();
select is(tests.err(w, $$select public.student_attendance(tests.id('S1'))$$), c, 'student_attendance: ' || w)
from (values ('anon', '42501'), ('ownerA', 'ok'), ('staffA3', 'ok'), ('staffA2', 'PT404'), ('ownerB', 'PT404'), ('teacherT', 'ok'),
             ('teacherT2', 'PT404'), ('studentSA', 'PT404')) x (w, c);
select tests.as_user('studentSA');
select is(public.student_attendance() - 'month', '{"rows": [], "subjects": []}'::jsonb, 'a student reads his own');
select tests.as_user('ownerA');
select is((select (x ->> 'present')::int from jsonb_array_elements(public.student_attendance(tests.id('S1'), private_today) -> 'subjects') x),
  (select count(*)::int from public.attendance where student_id = tests.id('S1') and status = 'present' and business_date >= date_trunc('month', private_today)), 'counts of the month')
from (select (now() at time zone 'Africa/Cairo')::date as private_today) d;

select tests.as_postgres();
select is(tests.err(w, $$select * from public.attendance_summary(tests.id('A'), current_date - 30, current_date + 1, tests.id('phys'))$$), c, 'summary: ' || w)
from (values ('anon', '42501'), ('ownerA', 'ok'), ('staffA1', 'ok'), ('staffA2', 'PT404'), ('ownerB', 'PT404'), ('teacherT', 'ok'),
             ('teacherT2', 'PT404'), ('studentSA', 'PT404')) x (w, c);
select is(tests.err('teacherT', $$select * from public.attendance_summary(tests.id('A'), current_date - 30, current_date, tests.id('chem'))$$), 'PT404', 'teacher: not another''s subject');
select is(tests.err('ownerA', $$select * from public.attendance_summary(tests.id('A'), current_date - 100, current_date)$$), 'PT422', 'three months at most');
select tests.as_user('ownerA');
select results_eq($$select student_number::int, present, absent, excused from public.attendance_summary(tests.id('A'), current_date - 30, current_date + 1, tests.id('phys')) where student_number in (2001, 2006)$$,
  $$values (2001, 3, 1, 0), (2006, 1, 0, 0)$$, 'counts per student');
select is((select array_agg(student_number::int) from public.attendance_summary(tests.id('A'), current_date - 30, current_date + 1, null, true)),
  array[2002, 2003, 2004, 2005, 2001], 'absence list: most absences first');

-- The center switched teachers off
select tests.as_postgres();
update public.centers set teachers_can_record_attendance = false where id = tests.id('A');
select is(tests.err('teacherT', $$select public.record_attendance(tests.id('five'), gen_random_uuid(), p_student_number => 2002)$$), 'PT404', 'teacher switched off: cannot record');
select is(tests.err('teacherT', $$select public.session_sheet(tests.id('five'))$$), 'ok', 'but still reads');
select tests.as_user('teacherT');
select is((select bool_or(can_record) from public.session_day(tests.id('A'))), false, 'and sees no button');
select is((select count(*)::int from public.session_day(tests.id('A')) where subject <> 'Physics'), 0, 'teacher: his subjects only');
select tests.as_postgres();
select is_empty($$select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'private' and p.proname in ('attendance_recorder', 'live_coverage', 'change_attendance', 'ensure_sessions', 'expected_students',
    'recordable_session', 'lock_student', 'attendance_reader_center_ids') and has_function_privilege('authenticated', p.oid, 'execute')$$, 'helpers are internal');
select * from finish();
rollback;
