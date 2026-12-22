-- Dashboards (step 16): each part needs its permission, figures equal the raw
-- rows on both sides of the live line, late changes are counted again.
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
create function tests.ask(p_who text, p_sql text) returns jsonb language plpgsql as $$
declare r jsonb;
begin
  perform tests.as_user(p_who);
  execute 'select to_jsonb(' || p_sql || ')' into r;
  perform tests.as_postgres();
  return r;
end $$;
create function tests.keep(p_key text, p_id uuid) returns void language sql security definer as $$insert into tests.fx values (p_key, p_id)$$;
create function tests.today() returns date language sql security definer as $$ select private.center_today(tests.id('A')) $$;
create function tests.dash(p_who text, p_ago integer default 40) returns jsonb language sql as
  $$ select tests.ask(p_who, format('public.center_dashboard(%L, %L)', tests.today() - p_ago, tests.today())) $$;
-- A session p_ago days ago; the first p_present students came, the rest did not.
create function tests.session(p_subject text, p_ago integer, p_present integer, p_all integer) returns uuid language plpgsql security definer as $$
declare v_id uuid; v_at timestamptz := ((tests.today() - p_ago) + time '12:00') at time zone 'Africa/Cairo';
begin
  insert into public.class_sessions (center_id, subject_id, teacher_user_id, starts_at, ends_at, status)
  values (tests.id('A'), tests.id(p_subject), (select teacher_user_id from public.subjects where id = tests.id(p_subject)), v_at, v_at + interval '1 hour', 'closed')
  returning id into v_id;
  insert into public.attendance (center_id, session_id, business_date, subject_id, student_id, status, method, recorded_at)
  select tests.id('A'), v_id, tests.today() - p_ago, tests.id(p_subject), tests.id('S' || n), (case when n <= p_present then 'present' else 'absent' end)::public.attendance_status, 'manual', now()
  from generate_series(1, p_all) n;
  return v_id;
end $$;
-- What the job does, without its commits.
create function tests.job() returns integer language plpgsql security definer as $$
declare d record; n integer := 0;
begin
  for d in delete from private.stats_dirty returning * loop
    perform private.refresh_center_stats(d.center_id, d.business_date, d.business_date); n := n + 1;
  end loop;
  return n;
end $$;
grant execute on all functions in schema tests to public;

insert into public.staff_permissions (center_id, user_id, permission) values
  (tests.id('A'), tests.id('staffA1'), 'reports.view'), (tests.id('A'), tests.id('staffA2'), 'cashbox.manage');
select tests.as_user('ownerA');
select tests.keep('phys', public.save_subject('Physics', 'G3', tests.id('teacherT')));
select tests.keep('chem', public.save_subject('Chemistry', null, null));
select tests.keep('pMonth', public.set_subject_price(tests.id('phys'), 'monthly', 30000));
select tests.keep('pBundle', public.set_subject_price(tests.id('chem'), 'session_bundle', 20000, 2, 30));
select public.set_teacher_agreement(tests.id('teacherT'), 6000);
select tests.keep('S' || n, (select student_id from public.register_student('Student ' || n, p_student_number => 2000 + n,
  p_enrollments => jsonb_build_array(jsonb_build_object('subject_id', tests.id('phys')), jsonb_build_object('subject_id', tests.id('chem'))))))
from generate_series(1, 4) n;
select public.sell_subscription(tests.id('S1'), gen_random_uuid(), tests.id('pMonth'), p_pay_piasters => 30000);
select public.sell_subscription(tests.id('S2'), gen_random_uuid(), tests.id('pBundle'), p_pay_piasters => 5000);
select public.save_cash_entry(gen_random_uuid(), 'expense', 7000, 'cash', 'Rent');
select public.save_cash_entry(gen_random_uuid(), 'take_out', 1000, 'cash');
select tests.as_postgres();

-- Who sees which part -----------------------------------------------------------
select is(tests.err(w, $$select public.center_dashboard(current_date, current_date)$$), e, format('center: %s %s', w, e))
from (values ('ownerA', 'ok'), ('staffA1', 'ok'), ('staffA2', 'ok'), ('staffA3', 'PT403'), ('staffB1', 'PT403'), ('teacherT', 'PT403'), ('studentSA', 'PT403'),
             ('admin', 'PT403'), ('anon', '42501')) x(w, e);
select is(tests.err(w, $$select public.teacher_dashboard()$$), e, format('teacher: %s %s', w, e))
from (values ('ownerA', 'PT403'), ('staffA1', 'PT403'), ('teacherT', 'ok'), ('teacherT2', 'ok'), ('studentSA', 'PT403'), ('anon', '42501')) x(w, e);
create function tests.parts(p_who text) returns text language sql as
  $$ select string_agg(key, ',' order by key) from jsonb_each(tests.dash(p_who)) where value <> 'null' and key not in ('today', 'by_month') $$;
select is(tests.parts('ownerA'), 'attendance,dues,lockouts,money,new,now,renewals', 'the owner sees all');
select is(tests.parts('staffA1'), 'attendance,new,now,renewals', 'reports.view: no money');
select is(tests.parts('staffA2'), 'money', 'cashbox.manage: only money');
select is(tests.err('ownerA', $$select public.center_dashboard(current_date, current_date - 1)$$), 'PT422', 'period backwards');
select is(tests.err('ownerA', $$select public.center_dashboard(current_date - 400, current_date)$$), 'PT422', 'period too long');

-- Figures -----------------------------------------------------------------------
select tests.session('phys', 0, 3, 4);
select tests.session('phys', 1, 2, 4);
select is((select count(*) from private.stats_dirty), 0::bigint, 'today and yesterday mark nothing');
select tests.keep('old', tests.session('phys', 5, 1, 4));
select tests.session('chem', 5, 4, 4);
select is(tests.dash('ownerA') #>> '{attendance,present}', '5', 'an old day waits for the job');
select is(tests.job(), 1, 'one day marked once');
select is((tests.dash('ownerA') -> 'attendance') - 'days' - 'subjects', '{"sessions": 4, "present": 10, "absent": 6}', 'rollup and live days together');
select is(jsonb_array_length(tests.dash('ownerA', 20) #> '{attendance,days}'), 3, 'three days with attendance');
select is(tests.dash('ownerA') #> '{attendance,subjects}', '[{"name": "Physics · G3", "present": 6, "absent": 6}]', 'only subjects with absence');
select ok((tests.dash('ownerA') ->> 'by_month')::boolean and not (tests.dash('ownerA', 31) ->> 'by_month')::boolean, 'long periods by month');
select is(tests.dash('ownerA', 0) #>> '{attendance,present}', '3', 'today alone');
select is(tests.ask('ownerA', format('public.center_dashboard(%L, %L)', tests.today() - 6, tests.today() - 4)) #>> '{attendance,present}', '5', 'old days alone');
select is(tests.dash('ownerA') -> 'now', '{"students": 5, "teachers": 1, "subjects": 2, "subscriptions": 2}', 'counts now');
select is(tests.dash('ownerA') -> 'new', '{"students": 5, "subscriptions": 2}', 'new ones, today live');
select private.refresh_center_stats(tests.id('A'), tests.today() - 3, tests.today() - 1);
select is(tests.dash('ownerA') -> 'new', '{"students": 5, "subscriptions": 2}', 'the nightly job counts nothing twice');
select is((tests.dash('ownerA') -> 'money') - 'days', '{"income": 35000, "expenses": 7000, "payouts": 0, "difference": 0}', 'money without the owner''s withdrawal');
select is(tests.dash('ownerA') #> '{money,days,0,spent}', '7000', '... by day');
select is(tests.dash('ownerA') -> 'dues', '{"owed": 18000, "teachers": 1, "waiting": 0}', 'teacher dues');
select is(tests.dash('ownerA') ->> 'renewals', '1', 'the bundle of two sessions is ending');
select is((select count(*) from private.renewal_rows(tests.id('A'))), 1::bigint, 'the same list as the screen');

-- A correction of an old day.
update public.attendance set status = 'excused', change_reason = 'ill that day' where session_id = tests.id('old') and status = 'absent' and student_id = tests.id('S4');
select is(tests.job(), 1, 'a correction marks the day');
select is(tests.dash('ownerA') #>> '{attendance,absent}', '5', 'and it is counted again');
update public.class_sessions set status = 'cancelled' where id = tests.id('old');
select tests.job();
select is(tests.dash('ownerA') #>> '{attendance,sessions}', '3', 'a cancelled session is gone');

-- Lockouts: own center only.
select private.write_audit(tests.id('A'), 'auth.lockout', 'login', null, '{}');
select private.write_audit(tests.id('B'), 'auth.lockout', 'login', null, '{}');
select is(tests.dash('ownerA') ->> 'lockouts', '1', 'the owner is told about locked logins');
select is(tests.dash('ownerB') #>> '{attendance,present}', '0', 'another center: nothing of A');
select is(tests.dash('ownerB') #>> '{now,students}', '1', '... and its own student');

-- Teacher -----------------------------------------------------------------------
select tests.as_user('teacherT');
select tests.keep('ex', gen_random_uuid());
select public.save_exam(tests.id('ex'), tests.id('phys'), 'Exam', 10, tests.today());
select public.save_grades(tests.id('ex'), jsonb_build_array(jsonb_build_object('student_id', tests.id('S1'), 'score', 8), jsonb_build_object('student_id', tests.id('S2'), 'score', 5)));
select public.publish_exam(tests.id('ex'));
select tests.as_postgres();
insert into public.schedule_slots (center_id, subject_id, weekday, starts_at, duration_minutes, created_at)
values (tests.id('A'), tests.id('phys'), extract(dow from tests.today()), '23:50', 60, now() - interval '30 days');
create temp table td as select tests.ask('teacherT', 'public.teacher_dashboard()') as j;
select is(j ->> 'students', '4', 'teacher: his students') from td;
select is(jsonb_array_length(j -> 'today'), 2, 'teacher: today''s sessions, made from the timetable') from td;
select is(j #>> '{today,0,expected}', '4', '... with how many are expected') from td;
select is(j #>> '{subjects,0,present}', '5', 'teacher: attendance of 30 days') from td;
select is(j #>> '{exams,0,average}', '6.50', 'teacher: average of the last exam') from td;
select is(j -> 'dues', '{"month": 18000, "balance": 18000}', 'teacher: his dues') from td;
select ok(j::text !~* 'chem|30000|phone', 'teacher: nothing of others, no price') from td;
select is(tests.ask('teacherT2', 'public.teacher_dashboard()') -> 'today', '[]', 'a new teacher: empty, no error');

-- Student -----------------------------------------------------------------------
update public.students set user_id = tests.id('studentSA') where id = tests.id('S2') and exists (select 1 from (select 1) x)
  and not exists (select 1 from public.students where user_id = tests.id('studentSA'));
update public.students set user_id = null where id = tests.id('SA');
update public.students set user_id = tests.id('studentSA') where id = tests.id('S2');
create temp table sd as select tests.ask('studentSA', 'public.my_student_home()') as j;
select is(j ->> 'student_number', '2002', 'student: his card') from sd;
select is((j #> '{subscriptions,0}') - 'ends_on', '{"title": "Chemistry", "ending": true, "sessions_left": 2}', 'student: sessions left and the warning') from sd;
select is(j #>> '{grades,0,rank}', '2', 'student: grade with rank') from sd;
select is(jsonb_array_length(j -> 'grades'), 1, 'student: one grade') from sd;
select ok(jsonb_array_length(j -> 'next_sessions') between 1 and 2, 'student: next sessions') from sd;
update public.class_sessions set status = 'cancelled' where subject_id = tests.id('phys') and starts_at > now();
select ok(not exists (select 1 from jsonb_array_elements(tests.ask('studentSA', 'public.my_student_home()') -> 'next_sessions') n
  where (n ->> 'starts_at')::timestamptz < (tests.today() + 1)::timestamp at time zone 'Africa/Cairo'), 'student: a cancelled session is not shown');
select ok((j #>> '{attendance,present}')::int >= 1, 'student: attendance of the month') from sd;

-- Admin ------------------------------------------------------------------------
insert into private.job_problems (job, center_id, detail) values ('reconcile', tests.id('A'), 'x');
select is(tests.err('admin', 'select * from public.admin_problems()'), 'ok', 'admin reads the problems of the jobs');
select is(tests.err('ownerA', 'select * from public.admin_problems()'), 'PT403', 'nobody else');
select * from finish();
rollback;
