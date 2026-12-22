-- Students (step 9): register, search, cards, import, archive, scan, home.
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

select tests.as_user('ownerA');
create temp table s on commit drop as select public.save_subject('Physics', 'G3', tests.id('teacherT')) as id;
create temp table s2 on commit drop as select public.save_subject('Maths', null, null) as id;
create temp table g on commit drop as
  select public.save_subject_group((select id from s), 'Sat') as a, public.save_subject_group((select id from s), 'Sun') as b,
         public.save_subject_group((select id from s2), 'Other') as c;
select public.add_schedule_slot((select id from s), 6, '16:00', 60, (select a from g));
select public.add_schedule_slot((select id from s), 0, '16:00', 60, (select b from g));
select tests.as_postgres();
grant select on s, s2, g to public;

-- Who may call what
create temp table calls (perm text, sql text);
insert into calls values
  ('w', $$select public.register_student('New Student')$$),
  ('w', $$select public.update_student(tests.id('SA'), 'Student SA')$$),
  ('w', $$select public.enroll_student(tests.id('SA'), (select id from s))$$),
  ('w', $$select public.import_students('[{"line": 1, "name": "Imported"}]')$$),
  ('w', $$select public.student_cards()$$),
  ('w', $$select public.renew_student_card(tests.id('SA'))$$),
  ('r', $$select public.search_students()$$),
  ('r', $$select public.student_details(tests.id('SA'))$$),
  ('o', $$select public.search_students(p_archived => true)$$),
  ('o', $$select public.restore_student(tests.id('SA'))$$),
  ('w', $$select public.archive_student(tests.id('SA'))$$);
select is(tests.err('anon', sql), '42501', 'anon refused: ' || sql) from calls;
select is(tests.err(w, sql), 'PT403', w || ' refused: ' || sql)
from calls, unnest(array['staffA3', 'teacherT', 'studentSA', 'admin']) w;
select is(tests.err('staffA1', sql), case perm when 'r' then 'ok' else 'PT403' end, 'reader: ' || sql) from calls;
select is(tests.err('ownerB', sql), 'PT404', 'another center refused: ' || sql) from calls where sql like '%tests.id(''SA'')%';
select is(tests.err('staffA2', sql), case perm when 'o' then 'PT403' else 'ok' end, 'writer: ' || sql) from calls;
select tests.as_user('ownerA');
select lives_ok($$select public.restore_student(tests.id('SA'))$$, 'owner restores');

-- Register with everything
create temp table r on commit drop as select * from public.register_student(
  'أحمد  عبد الرحمن', 'G3', '01012345678', null, 'sits in front', 'الحاج عبد الرحمن', '01112345678', 'father', 'paper',
  jsonb_build_array(jsonb_build_object('subject_id', (select id from s), 'group_id', (select a from g))));
grant select on r to public;
create temp table d on commit drop as select public.student_details((select student_id from r)) as j;
select is((select j ->> 'notes' from d), 'sits in front', 'notes');
select is((select j #>> '{guardians,0,phone}' from d), '01112345678', 'guardian saved');
select is((select j #>> '{guardians,0,is_primary}' from d), 'true', 'first guardian is the main one');
select is((select j #>> '{guardians,0,whatsapp}' from d), 'true', 'consent recorded');
select is((select j #>> '{enrollments,0,group}' from d), 'Sat', 'enrolled in the group');
select throws_ok($$select public.register_student('Ok Name', p_guardian_name => 'No Phone')$$, 'PT422', null, 'guardian without a phone');
select throws_ok($$select public.register_student('Ok Name', p_whatsapp_consent => 'paper')$$, 'PT422', null, 'consent without a guardian');
select throws_ok($$select public.register_student('Rolled Back', p_enrollments => jsonb_build_array(jsonb_build_object('subject_id', gen_random_uuid())))$$,
  'PT404', null, 'unknown subject');
select is_empty($$select * from public.search_students('Rolled Back')$$, 'nothing is left behind');

-- Groups
select throws_ok($$select public.enroll_student((select student_id from r), (select id from s), (select c from g))$$, 'PT404', null, 'group of another subject');
select lives_ok($$select public.enroll_student((select student_id from r), (select id from s), (select b from g))$$, 'move to the other group');
select lives_ok($$select public.enroll_student((select student_id from r), (select id from s))$$, 'enroll again');
select is((select public.student_details((select student_id from r)) #>> '{enrollments,0,group}'), 'Sun', 'moved, and stays when no group is given');
select is((select count(*)::int from public.enrollments where student_id = (select student_id from r)), 1, 'still one enrollment');

-- Search
select is((select count(*)::int from public.search_students(q)), n, 'search: ' || q)
from (values ('احمد', 1), ('عبدالرحمن', 1), ('أَحمد رحمن', 1), ('احمد سعيد', 0), ('%', 0), ('_', 0), ('1112345', 1), ('2345', 1),
             ('+0101234', 1), ('1001', 1), ('77', 0)) x (q, n);
select is((select count(*)::int from public.search_students(p_subject_id => (select id from s))), 1, 'by subject');
select is_empty($$select * from public.search_students('1001', p_after_number => 1001)$$, 'keyset');
select is((select count(*)::int from public.search_students(p_limit => 1)), 1, 'limit');

-- Notes never reach the student; the direct rename still works and syncs the login name
select tests.as_user('studentSA');
select throws_ok('select notes from public.students', '42501', null, 'the student cannot read notes');
select tests.as_user('staffA2');
select lives_ok($$update public.students set full_name = 'Renamed SA' where id = tests.id('SA')$$, 'direct rename');
select tests.as_postgres();
select is((select display_name from public.accounts where user_id = tests.id('studentSA')), 'Renamed SA', 'login name follows');

-- Cards
select tests.as_user('ownerA');
create temp table c1 on commit drop as select * from public.student_cards(
  p_from => (select student_number from r), p_to => (select student_number from r));
grant select on c1 to public;
select matches((select qr_token from c1), '^[0-9A-HJKMNP-TV-Z]{16}$', 'token');
select isnt((select activation_code from c1), (select activation_code from r), 'a new code');
select tests.as_postgres();
select ok(private.activation_code_valid((select student_id from r), (select activation_code from c1)), 'the printed code works');
select ok(not private.activation_code_valid((select student_id from r), (select activation_code from r)), 'the old one does not');
select tests.as_user('ownerA');
select is((select activation_code from public.student_cards(1001, 1001)), null, 'no code once activated');
select is((select activation_code from public.student_cards(p_from => (select student_number from r), p_to => (select student_number from r), p_new_codes => false)),
  null, 'no code when not asked');
select tests.as_postgres();
select ok(private.activation_code_valid((select student_id from r), (select activation_code from c1)), 'and the current one stays');
select tests.as_user('ownerA');
select ok(not exists (select 1 from public.student_cards(p_not_activated_only => true, p_new_codes => false) where student_number = 1001), 'not activated only');
select ok((select count(*) from public.student_cards(p_subject_id => (select id from s), p_new_codes => false)) = 1, 'cards of a subject');

-- Scan
create temp table q on commit drop as select 'CP1.' || (select qr_token from c1) as code,
  'CP1.' || (select qr_token from public.student_cards(1001, 1001)) as sa;
grant select on q to public;
select is((select student_id from public.student_by_card((select code from q))), (select student_id from r), 'owner scans');
select is_empty($$select * from public.student_by_card(substr((select code from q), 5))$$, 'the prefix is required');
select is_empty($$select * from public.student_by_card(null)$$, 'null');
select tests.as_user('teacherT');
select is((select full_name from public.student_by_card((select code from q))), 'أحمد  عبد الرحمن', 'his teacher scans');
select is_empty($$select * from public.student_by_card((select sa from q))$$, 'not a student of another subject');
select is((select count(*)::int from public.my_teaching_students(tests.id('A'), p_search => x)), n, 'teacher search: ' || x)
from (values ('احمد', 1), ('سعيد', 0), ((select student_number::text from r), 1)) v (x, n);
select throws_ok($$select public.student_details((select student_id from r))$$, 'PT403', null, 'no details for a teacher');
select tests.as_user('ownerB');
select is_empty($$select * from public.student_by_card((select code from q))$$, 'another center finds nothing');
select tests.as_user('staffA3');
select is_empty($$select * from public.student_by_card((select code from q))$$, 'staff without permission find nothing');
select tests.as_user('staffA2');
select lives_ok($$select public.renew_student_card((select student_id from r))$$, 'renew');
select is_empty($$select * from public.student_by_card((select code from q))$$, 'the lost card is dead');

-- Import
create temp table i (n int, j jsonb);
insert into i values (1, '[{"line":2,"name":"Imp One","grade":"G1","phone":"01000000001","guardian_name":"Par","guardian_phone":"01000000002"},
  {"line":3,"name":"Imp Two","number":"7000"},{"line":4,"name":"X"},{"line":5,"name":"Imp Bad","phone":"12"},
  {"line":6,"name":"Imp Taken","number":"1001"},{"line":7,"name":"Imp Num","number":"abc"},{"line":8,"name":"Imp G","guardian_name":"Only"},
  {"line":9,"name":"Imp Two","number":"7000"}]');
grant select on i to public;
select results_eq($$select line, result from public.import_students((select j from i), (select id from s), (select a from g))$$,
  $$values (2, 'added'), (3, 'added'), (4, 'name'), (5, 'phone'), (6, 'number_taken'), (7, 'number'), (8, 'guardian'), (9, 'exists')$$, 'each row says what happened');
select results_eq($$select line, result from public.import_students((select j from i)) where line < 4$$,
  $$values (2, 'exists'), (3, 'exists')$$, 'sending again adds nobody');
select is((select count(*)::int from public.search_students('imp', (select id from s))), 2, 'imported and enrolled');
select throws_ok($$select public.import_students('[]')$$, 'PT422', null, 'empty chunk');
select throws_ok($$select public.import_students((select jsonb_agg(jsonb_build_object('line', x, 'name', 'N')) from generate_series(1, 101) x))$$, 'PT422', null, 'chunk too big');
select throws_ok($$select public.import_students('[{"line":1,"name":"Imp Zed"}]', gen_random_uuid())$$, 'PT404', null, 'unknown subject stops the chunk');

-- Student home
select public.enroll_student(tests.id('SA'), (select id from s), (select a from g));
select tests.as_user('studentSA');
create temp table h on commit drop as select public.my_student_home() as j;
select is((select j ->> 'center_code' from h), 'centera', 'center');
select is((select j #>> '{subjects,0,teacher}' from h), 'Teacher T', 'teacher name');
select is((select jsonb_array_length(j #> '{subjects,0,slots}') from h), 1, 'only the times of his group');
select is((select j ? 'notes' from h), false, 'no notes');
select tests.as_postgres();
select is(tests.err('ownerA', 'select public.my_student_home()'), 'PT403', 'students only');

-- Archive
select tests.as_postgres();
insert into auth.sessions (id, user_id, created_at, updated_at) values (gen_random_uuid(), tests.id('studentSA'), now(), now());
select tests.as_user('staffA2');
select lives_ok($$select public.archive_student(tests.id('SA'))$$, 'archive');
select throws_ok($$select public.archive_student(tests.id('SA'))$$, 'PT404', null, 'twice');
select is_empty($$select * from public.search_students('1001')$$, 'gone from the list');
select throws_ok($$select public.student_details(tests.id('SA'))$$, 'PT404', null, 'staff cannot open it');
select throws_ok($$select public.register_student('Same Number', p_student_number => 1001)$$, 'PT409', null, 'the number stays his');
select is_empty($$select * from public.student_by_card((select sa from q))$$, 'his card is dead');
select tests.as_postgres();
select is((select count(*)::int from auth.sessions where user_id = tests.id('studentSA')), 0, 'signed out');
select is((select active from public.svc_resolve_student('centera', 1001)), false, 'cannot sign in');
select is((select count(*)::int from public.enrollments where student_id = tests.id('SA') and ended_at is null), 0, 'left his subjects');
select tests.as_user('ownerA');
select is((select count(*)::int from public.search_students(p_archived => true)), 1, 'the owner sees him');
select is((select public.student_details(tests.id('SA')) ->> 'archived'), 'true', 'and opens him');
select lives_ok($$select public.restore_student(tests.id('SA'))$$, 'restore');
select tests.as_postgres();
select is((select active from public.svc_resolve_student('centera', 1001)), true, 'can sign in again');
select is_empty($$select 1 from public.audit_log where summary::text ~ '01012345678|01112345678|sits in front'$$, 'no personal values in the audit log');
select * from finish();
rollback;
