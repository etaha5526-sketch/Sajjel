-- Attendance offline (step 11): what the phone keeps, and the batch it sends.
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
create function tests.ev(p_id text, p_session text, p_student text, p_cash bigint default null, p_at timestamptz default now() - interval '1 minute')
returns jsonb language sql as $$
  select jsonb_strip_nulls(jsonb_build_object('id', tests.id(p_id), 'session_id', tests.id(p_session), 'student_id', tests.id(p_student),
    'method', 'scan', 'recorded_at', p_at, 'cash_piasters', p_cash)) $$;
-- Sends events and returns "result[+receipt][ left N]" of each.
create function tests.sync(p_who text, variadic p_events jsonb[]) returns text[] language plpgsql as $$
declare j jsonb;
begin
  perform tests.as_user(p_who);
  j := public.sync_attendance(tests.id('A'), to_jsonb(p_events));
  perform tests.as_postgres();
  return array(select (e ->> 'result') || case when e ? 'receipt_number' then '+receipt' else '' end
                      || coalesce(' left ' || (e ->> 'cash_left_piasters'), '')
               from jsonb_array_elements(j) with ordinality x (e, n) order by n);
end $$;
-- [n] minutes ago, but never yesterday: the tests also run just after midnight.
create function tests.ago(n integer) returns timestamptz language sql security definer as $$
  select greatest(now() - make_interval(mins => n), private.center_today(tests.id('A'))::timestamp at time zone 'Africa/Cairo' + make_interval(secs => 60 - n)) $$;
grant execute on all functions in schema tests to public;
insert into public.staff_permissions (center_id, user_id, permission) values
  (tests.id('A'), tests.id('staffA3'), 'attendance.record'), (tests.id('A'), tests.id('staffA1'), 'attendance.edit');
select tests.keep('e' || n, gen_random_uuid()) from generate_series(1, 40) n;

select tests.as_user('ownerA');
select tests.keep('phys', public.save_subject('Physics', 'G3', tests.id('teacherT')));
select tests.keep('chem', public.save_subject('Chemistry', 'G3', null));
select tests.keep('g1', public.save_subject_group(tests.id('phys'), 'One'));
select tests.keep('pBundle', public.set_subject_price(tests.id('phys'), 'session_bundle', 20000, 3, 30));
select tests.keep('pOne', public.set_subject_price(tests.id('phys'), 'per_session', 5000));
select tests.keep('S' || n, (select student_id from public.register_student('Student ' || n, p_student_number => 2000 + n,
  p_enrollments => jsonb_build_array(jsonb_build_object('subject_id', tests.id('phys'), 'group_id', tests.id('g1'))))))
from generate_series(1, 8) n;
select tests.keep('out', (select student_id from public.register_student('Elsewhere')));
select public.enroll_student(tests.id('S1'), tests.id('chem'));
select public.sell_subscription(tests.id(s), gen_random_uuid(), tests.id('pBundle')) from unnest(array['S1', 'S8']) s;
select tests.keep('s1', public.create_session(tests.id('phys'), tests.ago(60), 60, tests.id('g1')));
select tests.keep('s2', public.create_session(tests.id('phys'), tests.ago(10), 60, tests.id('g1')));
select tests.keep('s3', public.create_session(tests.id('phys'), tests.ago(5), 60, tests.id('g1')));
select tests.keep('s4', public.create_session(tests.id('phys'), tests.ago(4), 60, tests.id('g1')));
select tests.keep('c1', public.create_session(tests.id('chem'), tests.ago(5), 60));
select tests.keep('later', public.create_session(tests.id('phys'), now() + interval '3 days', 60, tests.id('g1')));
select tests.as_user('ownerB');
select tests.keep('physB', public.save_subject('Physics B'));
select tests.keep('sB', public.create_session(tests.id('physB'), now(), 60));
select tests.as_postgres();

-- The batch -------------------------------------------------------------------
select is(tests.err('anon', $$select public.sync_attendance(tests.id('A'), '[]')$$), '42501', 'anon cannot sync');
select is(tests.err('ownerA', format($$select public.sync_attendance(tests.id('A'), %L)$$, x)), 'PT422', 'refused: ' || x)
from (values ('[{"id": "x"}]'), ('[1]'), ('[{"id": "00000000-0000-0000-0000-000000000001"}]')) v (x);
select is(tests.err('ownerA', format($$select public.sync_attendance(tests.id('A'), %L)$$, jsonb_build_array(e))), 'PT422', why)
from (values (tests.ev('e1', 's1', 'S1') || '{"method": "auto"}', 'method auto'), (tests.ev('e1', 's1', 'S1') || '{"method": "?"}', 'unknown method'),
             (tests.ev('e1', 's1', 'S1') || '{"recorded_at": "infinity"}', 'endless time'), (tests.ev('e1', 's1', 'S1', 0), 'no cash is no cash'),
             (tests.ev('e1', 's1', 'S1', -5), 'negative cash')) v (e, why);
select is(tests.err('ownerA', format($$select public.sync_attendance(tests.id('A'), %L)$$,
  jsonb_build_array(tests.ev('e1', 's1', 'S1'), tests.ev('e1', 's1', 'S2')))), 'PT422', 'the same id twice');
select is((select count(*)::int from public.attendance where session_id = tests.id('s1')), 0, 'a refused batch leaves nothing');

select is(tests.sync('ownerA', tests.ev('e1', 's1', 'S1'), tests.ev('e2', 's1', 'S2'), tests.ev('e3', 's1', 'S3', 5000)),
  array['recorded', 'recorded', 'recorded+receipt'], 'subscribed, let in, paid at the door');
select is(tests.sync('ownerA', tests.ev('e1', 's1', 'S1'), tests.ev('e2', 's1', 'S2'), tests.ev('e3', 's1', 'S3', 5000)),
  array['recorded', 'recorded', 'recorded+receipt'], 'the same batch again gives the same answer');
select results_eq($$select count(*)::int, count(distinct student_id)::int from public.attendance where session_id = tests.id('s1')$$, 'values (3, 3)', 'nobody twice');
select is((select sessions_used from public.subscriptions where student_id = tests.id('S1') and kind = 'session_bundle'), 1, 'one session used once');
select is((select count(*)::int from public.payments where student_id = tests.id('S3')), 1, 'paid once');
select is((select price_piasters - paid_piasters from public.subscriptions where student_id = tests.id('S2')), 5000::bigint, 'let in: a debt');
select is((select recorded_at from public.attendance where id = tests.id('e1')), now() - interval '1 minute', 'keeps the time of the phone');
select is(tests.sync('staffA3', tests.ev('e4', 's1', 'S1')), array['already'], 'another phone had him too');

-- Cash that no session accounts for goes back to a person
select is(tests.sync('ownerA', tests.ev('e5', 's2', 'S1', 5000)), array['recorded left 5000'], 'he had a subscription after all');
select is(tests.sync('ownerA', tests.ev('e5', 's2', 'S1', 5000)), array['recorded left 5000'], 'and says so again');
select is(tests.sync('ownerA', tests.ev('e6', 's2', 'S2', 7000)), array['recorded+receipt left 2000'], 'more than the price');
select is(tests.sync('ownerA', tests.ev('e7', 's2', 'S3', 3000)), array['recorded+receipt'], 'less than the price: the rest is owed');
select is((select price_piasters - paid_piasters from public.subscriptions s join public.attendance a on a.subscription_id = s.id where a.id = tests.id('e7')),
  2000::bigint, 'the rest');
select is(tests.sync('staffA3', tests.ev('e8', 's2', 'S4', 5000)), array['recorded left 5000'], 'who may not collect does not collect');
select is(tests.sync('ownerA', tests.ev('e9', 's2', 'S4', 5000)), array['already+receipt'], 'the desk pays the debt of the other phone');
select is((select count(*)::int from public.audit_log where action = 'attendance.sync_review' and (summary ->> 'cash_left')::int > 0), 4, 'cash left over is audited each time');

-- What cannot be recorded
select is(tests.sync('ownerA', tests.ev('e10', 'c1', 'S1', 1000), tests.ev('e11', 's2', 'out'), tests.ev('e12', 'sB', 'S1'), tests.ev('e13', 's2', 'SB'),
                     tests.ev('e14', 'later', 'S5'), tests.ev('e15', 's2', 'S5')),
  array['no_subscription left 1000', 'not_in_subject', 'session_not_found', 'not_found', 'refused', 'recorded'], 'one bad event does not stop the others');
select is((select count(*)::int from public.attendance where session_id in (tests.id('c1'), tests.id('sB'), tests.id('later'))), 0, 'refused means not recorded');
select ok(exists (select 1 from public.audit_log where action = 'attendance.sync_review' and entity_id = tests.id('c1')::text
                  and summary ->> 'result' = 'no_subscription' and actor_id = tests.id('ownerA')), 'and leaves a trace');
update public.class_sessions set status = 'cancelled' where id = tests.id('c1');
select is(tests.sync('ownerA', tests.ev('e16', 'c1', 'S1')), array['session_cancelled'], 'cancelled meanwhile');

-- Teachers
select is(tests.sync('teacherT', tests.ev('e17', 's2', 'S6'), tests.ev('e18', 'c1', 'S1')), array['recorded', 'session_not_found'], 'a teacher: only his subjects');
select is(tests.sync('teacherT', tests.ev('e19', 's2', 'S7', 5000)), array['recorded left 5000'], 'a teacher never collects');

-- Undone before the answer arrived
select tests.as_user('ownerA');
select public.correct_attendance(tests.id('s2'), tests.id('S5'), 'void', 'mistake');
select is(tests.sync('ownerA', tests.ev('e15', 's2', 'S5')), array['recorded'], 'sending it again does not bring it back');
select is((select status::text from public.attendance where id = tests.id('e15')), 'void', 'the correction stays');

-- Ended while a phone was offline (now() stands still in a test)
select tests.as_user('ownerA');
select public.close_session(tests.id('s3'));
select tests.as_postgres();
select is(tests.sync('staffA3', tests.ev('e20', 's3', 'S2')), array['recorded'], 'scanned before the end: absent becomes present');
select is((select status::text || coalesce(change_reason, '') from public.attendance where session_id = tests.id('s3') and student_id = tests.id('S2')),
  'presentrecorded offline', 'with a reason');
select is(tests.sync('staffA3', tests.ev('e21', 's3', 'S3', null, now() + interval '1 hour')), array['session_closed'], 'not after the end');
select is(tests.err('staffA3', $$select public.record_attendance(tests.id('s3'), gen_random_uuid(), p_student_id => tests.id('S3'))$$), 'PT409', 'online stays closed');

-- Clock and age
select is(tests.sync('ownerA', tests.ev('e22', 's4', 'S1', null, '2001-01-01'), tests.ev('e23', 's4', 'S2', null, now() + interval '5 years')),
  array['recorded', 'recorded'], 'a wrong clock');
select ok((select bool_and(a.recorded_at between s.starts_at - interval '1 day' and now()) from public.attendance a
           join public.class_sessions s on s.id = a.session_id where s.id = tests.id('s4')), 'is put near the session');
set local session_replication_role = replica;
insert into public.class_sessions (id, center_id, subject_id, group_id, starts_at, ends_at, business_date)
values (tests.id('e40'), tests.id('A'), tests.id('phys'), tests.id('g1'), now() - interval '40 days', now() - interval '40 days' + interval '1 hour', current_date - 40);
set local session_replication_role = origin;
select tests.keep('old', tests.id('e40'));
select is(tests.sync('ownerA', tests.ev('e24', 'old', 'S1')), array['too_old'], 'older than a month');

-- What the phone keeps --------------------------------------------------------
select is(tests.err(w, $$select public.offline_pack(tests.id('A'))$$), c, 'offline_pack: ' || w)
from (values ('anon', '42501'), ('ownerA', 'ok'), ('staffA3', 'ok'), ('staffA2', 'PT403'), ('ownerB', 'PT403'), ('teacherT', 'ok'),
             ('teacherT2', 'PT403'), ('studentSA', 'PT403'), ('admin', 'PT403')) x (w, c);
insert into public.schedule_slots (center_id, subject_id, group_id, weekday, starts_at, duration_minutes, created_at)
select tests.id('A'), tests.id('phys'), tests.id('g1'), d, '23:30', 20, now() - interval '30 days' from generate_series(0, 6) d;
create function tests.pack(p_who text) returns jsonb language plpgsql as $$
declare j jsonb;
begin
  perform tests.as_user(p_who); j := public.offline_pack(tests.id('A')); perform tests.as_postgres(); return j;
end $$;
create temp table packs as select w, tests.pack(w) as j from unnest(array['ownerA', 'staffA3', 'teacherT', 'staffA1']) w;
create temp view pack_students as
  select w, sb ->> 'subject_id' as subject, st.* , st1 as raw from packs, jsonb_array_elements(j -> 'subjects') sb, jsonb_array_elements(sb -> 'students') st1,
    jsonb_to_record(st1) st (student_id uuid, card text, allowed boolean, coverage text, sessions_left int, due_piasters bigint);
select ok((select j -> 'sessions' @> jsonb_build_array(jsonb_build_object('session_id', tests.id('s1'), 'subject_id', tests.id('phys'), 'group_id', tests.id('g1'), 'can_edit', true))
           from packs where w = 'ownerA'), 'sessions with their subject and group');
select ok((select exists (select 1 from jsonb_array_elements(j -> 'sessions') s where (s ->> 'business_date')::date = (j ->> 'today')::date + 1)
           from packs where w = 'ownerA'), 'tomorrow is there too');
select is((select s -> 'marks' -> tests.id('S1')::text ->> 'status' from packs, jsonb_array_elements(j -> 'sessions') s
           where w = 'ownerA' and s ->> 'session_id' = tests.id('s1')::text), 'present', 'who is recorded already');
select is((select count(*)::int from pack_students where w = 'ownerA' and subject = tests.id('phys')::text), 8, 'every student of the subject');
select results_eq($$select coverage, sessions_left from pack_students where w = 'ownerA' and student_id = tests.id('S8') and subject = tests.id('phys')::text$$,
  $$values ('session_bundle', 3)$$, 'what is left');
select is((select card from pack_students where w = 'ownerA' and student_id = tests.id('S1') limit 1),
  (select left(encode(sha256(convert_to('CP1.' || qr_token, 'UTF8')), 'hex'), 32) from public.students where id = tests.id('S1')), 'the card as a hash');
select ok(not exists (select 1 from packs, public.students t where t.center_id = tests.id('A') and strpos(j::text, t.qr_token) > 0), 'never the card itself');
select ok((select bool_or(due_piasters > 0) from pack_students where w = 'ownerA'), 'the owner sees debts');
select ok((select bool_and(due_piasters is null) from pack_students where w = 'staffA3'), 'staff without payments.collect do not');
select ok((select not (j::text ~ 'piasters": [0-9]|coverage|sessions_left|ends_on') from packs where w = 'teacherT'), 'a teacher gets nothing about money');
select is((select count(distinct subject)::int from pack_students where w = 'teacherT'), 1, 'a teacher gets his subject only');
select is((select jsonb_array_length(j -> 'sessions') from packs where w = 'staffA1'), 0, 'who may not record gets no students');
select ok((select bool_and(allowed) from pack_students where w = 'ownerA' and subject = tests.id('phys')::text), 'a price for one session lets everybody in');

-- Tomorrow follows the timetable
create temp view planned as select * from public.class_sessions
  where subject_id = tests.id('phys') and created_by is null and starts_at > now() and business_date > private.center_today(tests.id('A'));
select is((select count(*)::int from planned), 1, 'one planned session');
select tests.as_user('ownerA');
select public.save_subject('Physics', 'G3', null, tests.id('phys'));
select tests.as_postgres();
select is((select teacher_user_id from planned), null, 'a new teacher takes it over');
delete from public.schedule_slots where subject_id = tests.id('phys');
select is((select count(*)::int from planned), 0, 'no slot, no session');
select ok(exists (select 1 from public.class_sessions where id = tests.id('later')), 'an extra session stays');

select * from finish();
rollback;
