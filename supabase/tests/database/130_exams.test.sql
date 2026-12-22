-- Exams on screen (step 14): who makes them, grades, ranks, history, notes.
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
create function tests.today() returns date language sql security definer as $$ select private.center_today(tests.id('A')) $$;
create function tests.ask(p_who text, p_sql text) returns jsonb language plpgsql as $$
declare j jsonb;
begin
  perform tests.as_user(p_who);
  execute 'select to_jsonb(' || p_sql || ')' into j;
  perform tests.as_postgres();
  return j;
end $$;
-- '{"S1": 40, "S2": null, "S3": "x"}' as the app sends it; "x" removes.
create function tests.grade(p_who text, p_exam text, p_grades jsonb, p_reason text default null) returns text language sql as $$
  select tests.err(p_who, format('select public.save_grades(tests.id(%L), %L, %L)', p_exam,
    (select jsonb_agg(jsonb_build_object('student_id', tests.id(key)) || case when value = '"x"' then '{"remove": true}' else jsonb_build_object('score', value) end)
     from jsonb_each(p_grades)), p_reason)) $$;
create function tests.exam(p_who text, p_id text, p_subject text, p_title text default 'Exam', p_max numeric default 50, p_ago integer default 0, p_group text default null)
returns text language sql as $$
  select tests.err(p_who, format('select public.save_exam(tests.id(%L), tests.id(%L), %L, %L, tests.today() - %s, tests.id(%L))', p_id, p_subject, p_title, p_max, p_ago, p_group)) $$;
-- "score/rank[=]" of the sheet, by student number.
create function tests.sheet(p_who text, p_exam text) returns text language sql as $$
  select string_agg(coalesce(s ->> 'score', case when s ? 'entered' then 'absent' else '-' end) || coalesce('/' || (s ->> 'rank'), '') || case when s ? 'tied' then '=' else '' end, ' '
                    order by (s ->> 'student_number')::int)
  from jsonb_array_elements(tests.ask(p_who, format('public.exam_sheet(tests.id(%L))', p_exam)) -> 'students') s $$;
grant execute on all functions in schema tests to public;
insert into public.staff_permissions (center_id, user_id, permission) values
  (tests.id('A'), tests.id('staffA3'), 'exams.manage'), (tests.id('A'), tests.id('staffA1'), 'guardians.manage');
select tests.keep(k, gen_random_uuid()) from unnest(array['x1', 'x2', 'x3', 'x4', 'xB', 'n1', 'n2', 'n3']) k;

select tests.as_user('ownerA');
select tests.keep('phys', public.save_subject('Physics', 'G3', tests.id('teacherT')));
select tests.keep('chem', public.save_subject('Chemistry', 'G3', null));
select tests.keep('g1', public.save_subject_group(tests.id('phys'), 'One'));
select tests.keep('g2', public.save_subject_group(tests.id('phys'), 'Two'));
select tests.keep('S' || n, (select student_id from public.register_student('Student ' || n, p_student_number => 2000 + n,
  p_enrollments => jsonb_build_array(jsonb_build_object('subject_id', tests.id('phys'), 'group_id', tests.id(case when n <= 4 then 'g1' else 'g2' end))))))
from generate_series(1, 6) n;
select public.enroll_student(tests.id('SA'), tests.id('phys'), tests.id('g1'));
select tests.keep('out', (select student_id from public.register_student('Elsewhere')));
select tests.as_user('ownerB');
select tests.keep('physB', public.save_subject('Physics B', null, tests.id('teacherT')));
select tests.as_postgres();

-- Making exams ----------------------------------------------------------------
select is(tests.exam(who, 'x1', 'phys'), 'PT404', who || ' cannot make an exam') from unnest(array['ownerA', 'staffA3', 'ownerB', 'teacherT2', 'studentSA', 'admin']) who;
select is(tests.exam('anon', 'x1', 'phys'), '42501', 'anon cannot make an exam');
select is(tests.exam('teacherT', 'x1', 'chem'), 'PT404', 'nor a teacher in a subject that is not his');
select is(tests.exam('teacherT', 'x1', 'phys', t, m, a), 'PT422', why)
from (values ('E', 50, 0, 'short title'), (E'Ex\nam', 50, 0, 'line break'), ('Exam', 0, 0, 'maximum of zero'), ('Exam', 1001, 0, 'huge maximum'), ('Exam', 9.999, 0, 'three decimals'),
             ('Exam', 50, 400, 'too old'), ('Exam', 50, -400, 'too far')) v (t, m, a, why);
select is(tests.exam('teacherT', 'x1', 'physB', p_group => 'g1'), 'PT404', 'a group of another subject');
select is(tests.exam('teacherT', 'x1', 'phys', 'Exam one', 50, 10), 'ok', 'his teacher makes it');
select is(tests.exam('teacherT', 'x1', 'phys', 'Exam one', 50, 10), 'ok', 'the same again is fine');
select is((select count(*)::int from public.audit_log where entity_id = tests.id('x1')::text), 1, 'and changes nothing');
select is(tests.exam('teacherT', 'x1', 'physB', 'Exam one'), 'PT404', 'an exam does not move to another subject');
select is(tests.exam('teacherT', 'x1', 'phys', 'Exam 1', 60, 9), 'ok', 'edited');
select is(tests.exam('teacherT', 'x1', 'phys', 'Exam 1', 50, 10), 'ok', 'and back');
select is(tests.exam('teacherT', 'x2', 'phys', 'Group exam', 20, 5, 'g1'), 'ok', 'for one group');
select is(tests.exam('teacherT', 'x3', 'phys', 'Next week', 20, -7), 'ok', 'planned');
select is(tests.exam('teacherT', 'xB', 'physB', 'Other center'), 'ok', 'in his other center');

-- Entering grades --------------------------------------------------------------
select is(tests.grade(who, 'x1', '{"S1": 40}'), 'PT404', who || ' cannot enter grades') from unnest(array['ownerA', 'staffA3', 'ownerB', 'teacherT2', 'studentSA']) who;
select is(tests.grade('teacherT', 'x3', '{"S1": 10}'), 'PT409', 'not before the exam');
select is(tests.grade('teacherT', 'x1', g::jsonb), e, why)
from (values ('{"S1": 50.01}', 'PT422', 'above the maximum'), ('{"S1": -1}', 'PT422', 'negative'), ('{"S1": 1.234}', 'PT422', 'three decimals'), ('{"S1": "40"}', 'PT422', 'text'),
             ('{"S1": 40, "out": 30}', 'PT404', 'one student outside the subject refuses all'), ('{"S1": 40, "SB": 30}', 'PT404', 'a student of another center')) v (g, e, why);
select is(tests.err('teacherT', format('select public.save_grades(tests.id(''x1''), %L)', g)), 'PT422', 'refused: ' || g)
from (values ('[]'), ('{}'), ('[1]'), ('[{"score": 1}]'), ('[{"student_id": "x", "score": 1}]'), ('[{"student_id": "00000000-0000-0000-0000-000000000001"}]'),
             ('[{"student_id": "00000000-0000-0000-0000-000000000001", "score": 1}, {"student_id": "00000000-0000-0000-0000-000000000001", "score": 2}]')) v (g);
select is((select count(*)::int from public.exam_results), 0, 'nothing was saved');
select is(tests.err('teacherT', $$select public.publish_exam(tests.id('x1'))$$), 'PT409', 'nothing to publish');
select is(tests.grade('teacherT', 'x1', '{"S1": 40, "S2": 45.5, "S3": 40, "S4": null, "S5": 12, "SA": 40}'), 'ok', 'many at once');
select is(tests.sheet('teacherT', 'x1'), '40.00/2= 40.00/2= 45.50/1 40.00/2= absent 12.00/5 -', 'sheet with ranks; equal grades share one');
select is(tests.grade('teacherT', 'x1', '{"S1": 41, "S5": "x", "S6": "x"}'), 'ok', 'before publishing: change and remove, no reason');
select is(tests.grade('teacherT', 'x1', '{"S1": 41, "S5": "x"}'), 'ok', 'the same again');
select is((select string_agg(old_score || '>' || coalesce(new_score::text, 'removed'), ' ' order by id) from public.exam_grade_changes), '12.00>removed 40.00>41.00', 'each change kept once');
select is(tests.exam('teacherT', 'x1', 'phys', 'Exam 1', 45, 10), 'PT409', 'the maximum cannot drop below a grade');

-- Publishing --------------------------------------------------------------------
select is(jsonb_array_length(tests.ask('studentSA', 'public.student_exams()') -> 'exams'), 0, 'nothing before publishing');
select is(tests.err(who, $$select public.publish_exam(tests.id('x1'))$$), 'PT404', who || ' cannot publish') from unnest(array['ownerA', 'staffA3', 'teacherT2']) who;
select is(tests.err('teacherT', $$select public.publish_exam(tests.id('x1'))$$), 'ok', 'published');
select is(tests.err('teacherT', $$select public.publish_exam(tests.id('x1'))$$), 'ok', 'twice is fine');
select is(tests.exam('teacherT', 'x1', 'phys', 'Exam 1', 100, 10), 'PT409', 'the maximum is fixed now');
select is(tests.exam('teacherT', 'x1', 'phys', 'Exam 1 final', 50, 10), 'ok', 'the title is not');
select is(tests.grade('teacherT', 'x1', '{"S6": 30}'), 'ok', 'a missing grade still goes in');
select is(tests.grade('teacherT', 'x1', '{"S1": 41}'), 'ok', 'the same grade needs no reason');
select is(tests.grade('teacherT', 'x1', g::jsonb), 'PT422', 'published, no reason: ' || g) from unnest(array['{"S1": 40}', '{"S1": null}', '{"S1": "x"}']) g;
select is(tests.grade('teacherT', 'x1', '{"S1": 40}', 'no'), 'PT422', 'too short a reason');
select is(tests.grade('teacherT', 'x1', '{"S1": 40}', ' Counted again '), 'ok', 'with a reason');
select results_eq($$select h.old_score, h.new_score, h.reason, h.changed_by from tests.id('x1') e, lateral public.grade_history(e, tests.id('S1')) h$$,
  $$select null::numeric, null::numeric, null::text, null::text where false$$, 'no history without a session');
select is(tests.ask(who, $$(select array_agg(coalesce(reason, '') || changed_by) from public.grade_history(tests.id('x1'), tests.id('S1')))$$), '["Counted againTeacher T", "Teacher T"]', 'history for ' || who)
from unnest(array['ownerA', 'staffA3', 'teacherT']) who;
select is(tests.ask(who, $$(select count(*) from public.grade_history(tests.id('x1'), tests.id('S1')))$$), '0', 'no history for ' || who) from unnest(array['ownerB', 'teacherT2', 'studentSA', 'staffA2']) who;
select ok(exists (select 1 from public.audit_log where action = 'exam.grade_change' and summary ->> 'published' = 'true'), 'audited as published');
-- A reason given once does not stay for the next change.
select is(tests.grade('teacherT', 'x2', '{"S1": 10, "SA": 20}'), 'ok', 'another exam');
select is(tests.grade('teacherT', 'x2', '{"S1": 11}'), 'ok', 'changed without a reason');
select is((select reason from public.exam_grade_changes order by id desc limit 1), null, 'no reason is stored');

-- What the student sees ----------------------------------------------------------
select is(tests.ask('studentSA', 'public.student_exams()') -> 'exams' #- '{0,id}' #- '{0,subject_id}' #- '{0,held_on}',
  '[{"title": "Exam 1 final", "subject": "Physics · G3", "max_score": 50.00, "score": 40.00, "published": true, "rank": 2, "tied": true}]',
  'student: grade and rank, tied; no average, nothing unpublished');
select is(tests.err('studentSA', $$select public.student_exams(tests.id('S1'))$$), 'PT404', 'not another student');
select is(tests.err('studentSA', $$select public.exam_sheet(tests.id('x1'))$$), 'PT404', 'not the sheet');
select is(tests.err('studentSA', $$select public.grades_report(tests.id('A'), current_date, current_date)$$), 'PT403', 'not the report');
select is(tests.ask('studentSA', $$(select count(*) from public.exam_list(tests.id('A')))$$), '0', 'not the list');

-- What the teacher and the center see --------------------------------------------
select is(jsonb_array_length(tests.ask(who, $$public.student_exams(tests.id('SA'))$$) -> 'exams'), 2, who || ' also sees unpublished grades') from unnest(array['ownerA', 'staffA3', 'teacherT']) who;
select is(tests.ask('ownerA', $$public.student_exams(tests.id('SA'))$$) -> 'exams' -> 1 -> 'average', '39.10', 'and the average of who sat it');
select is(tests.err(who, $$select public.student_exams(tests.id('SA'))$$), 'PT404', 'not ' || who) from unnest(array['ownerB', 'staffA2', 'teacherT2', 'admin']) who;
select is(jsonb_array_length(tests.ask('teacherT', $$public.student_exams(tests.id('SA'))$$) -> 'note_subjects') > 0, true, 'the teacher is told where he may write notes');
select is(tests.ask(who, $$public.student_exams(tests.id('SA'))$$) -> 'note_subjects', '[]', who || ' writes no notes') from unnest(array['ownerA', 'staffA3']) who;
select is(tests.ask('studentSA', 'public.student_exams()') -> 'note_subjects', '[]', 'nor does the student');
select is(tests.err('teacherT', $$select public.student_exams(tests.id('out'))$$), 'PT404', 'not a student of nobody''s subject');
select is(tests.sheet('ownerA', 'x2'), '20.00/1 11.00/2 - - -', 'a group exam lists its group');
select is(tests.ask(who, $$public.exam_sheet(tests.id('x1'))$$) -> 'can_grade', to_jsonb(who = 'teacherT'), who || ' may grade?') from unnest(array['ownerA', 'staffA3', 'teacherT']) who;
select is(tests.err(who, $$select public.exam_sheet(tests.id('x1'))$$), 'PT404', 'no sheet for ' || who) from unnest(array['ownerB', 'staffA2', 'teacherT2']) who;
select is(tests.ask('teacherT', $$(select array_agg(title || ' ' || graded || ' ' || coalesce(average::text, '-')) from public.exam_list(tests.id('A')))$$),
  '["Next week 0 -", "Group exam 2 15.50", "Exam 1 final 5 39.10"]', 'the list, newest first');
select is(tests.ask('ownerA', $$(select array_agg(b.title) from public.exam_list(tests.id('A'), p_limit => 1) a, lateral public.exam_list(tests.id('A'), null, a.held_on, a.id) b)$$),
  '["Group exam", "Exam 1 final"]', 'the next page');
select is(tests.ask(who, $$(select count(*) from public.exam_list(tests.id('A')))$$), '0', 'no list for ' || who) from unnest(array['ownerB', 'staffA2', 'teacherT2']) who;

-- Report -------------------------------------------------------------------------
create function tests.report(p_who text, p_more text default '') returns jsonb language sql as $$
  select tests.ask(p_who, 'public.grades_report(tests.id(''A''), tests.today() - 30, tests.today()' || p_more || ')') $$;
grant execute on function tests.report(text, text) to public;
select is(tests.report('ownerA') - 'students' - 'exams', '{"average": 78.0, "students_count": 6}', 'average of all grades');
select is(tests.report('ownerA') -> 'students' -> 0 ->> 'full_name', 'Student 2', 'best first');
select is(tests.report('ownerA') -> 'students' -> -1 ->> 'missed', '1', 'who sat nothing comes last');
select is(tests.report('teacherT'), tests.report('ownerA'), 'the same for his teacher');
select is(jsonb_array_length(tests.report('ownerA', ', tests.id(''chem'')') -> 'exams'), 0, 'by subject');
select is(jsonb_array_length(tests.report('ownerA', ', null, tests.id(''teacherT'')') -> 'exams'), 2, 'by teacher');
select is(tests.err(who, $$select public.grades_report(tests.id('A'), current_date, current_date)$$), 'PT403', 'no report for ' || who) from unnest(array['ownerB', 'staffA2', 'teacherT2']) who;
select is(tests.err('ownerA', $$select public.grades_report(tests.id('A'), current_date, current_date + 400)$$), 'PT422', 'too long a period');

-- Leaving, deleting ---------------------------------------------------------------
select tests.as_user('ownerA');
select public.end_enrollment(e.id) from public.enrollments e where e.student_id = tests.id('SA') and e.subject_id = tests.id('phys');
select tests.as_postgres();
select is(jsonb_array_length(tests.ask('studentSA', 'public.student_exams()') -> 'exams'), 1, 'he keeps his grade after leaving');
select is(tests.grade('teacherT', 'x1', '{"SA": 42}', 'Counted again'), 'ok', 'and it can still be corrected');
select is(tests.grade('teacherT', 'xB', '{"SB": 5}'), 'PT404', 'not a student outside the subject');
select is(tests.err('ownerA', $$select public.delete_exam(tests.id('x1'))$$), 'PT404', 'the center cannot delete');
select is(tests.err('teacherT', $$select public.delete_exam(tests.id('x1'))$$), 'ok', 'his teacher can');
select is(jsonb_array_length(tests.ask('studentSA', 'public.student_exams()') -> 'exams'), 0, 'gone for the student');
select is(tests.err('teacherT', $$select public.exam_sheet(tests.id('x1'))$$), 'PT404', 'and for him');
select is(tests.exam('teacherT', 'x1', 'phys', 'Exam 1'), 'PT404', 'its id is not used again');
select ok((select summary ->> 'grades' = '6' and summary ->> 'published' = 'true' from public.audit_log where action = 'exam.delete'), 'audited with what went');

-- Notes ---------------------------------------------------------------------------
create function tests.note(p_who text, p_id text, p_student text, p_body text, p_report boolean default false, p_shown boolean default false) returns text language sql as $$
  select tests.err(p_who, format('select public.save_note(tests.id(%L), tests.id(%L), tests.id(''phys''), %L, %L, %L)', p_id, p_student, p_body, p_report, p_shown)) $$;
create function tests.notes(p_who text, p_student text) returns text language sql as $$
  select string_agg(n ->> 'body', ',' order by n ->> 'body') from jsonb_array_elements(tests.ask(p_who, format('(select jsonb_agg(x) from public.student_notes(tests.id(%L)) x)', p_student))) n $$;
grant execute on all functions in schema tests to public;
select tests.as_user('ownerA');
select public.enroll_student(tests.id('SA'), tests.id('phys'), tests.id('g1'));
select tests.as_postgres();
select is(tests.note(who, 'n1', 'SA', 'Note'), 'PT404', who || ' cannot write notes') from unnest(array['ownerA', 'staffA1', 'teacherT2', 'studentSA']) who;
select is(tests.note('teacherT', 'n1', 'out', 'Note'), 'PT404', 'not about a student of somebody else');
select is(tests.note('teacherT', 'n1', 'SA', 'x'), 'PT422', 'too short');
select is(tests.note('teacherT', 'n1', 'SA', 'Private'), 'ok', 'private');
select is(tests.note('teacherT', 'n1', 'SA', 'Private'), 'ok', 'twice is one');
select is(tests.note('teacherT', 'n2', 'SA', 'Shown', true, true), 'ok', 'shown');
select is(tests.note('teacherT', 'n1', 'S1', 'Private'), 'PT404', 'a note does not move');
select is(tests.notes(who, 'SA'), 'Private,Shown', who || ' reads both') from unnest(array['ownerA', 'staffA1', 'teacherT']) who;
select is(tests.err(who, $$select * from public.student_notes(tests.id('SA'))$$), 'PT404', 'not ' || who) from unnest(array['ownerB', 'staffA2', 'staffA3', 'teacherT2', 'studentSB']) who;
select is(tests.notes('studentSA', null), 'Shown', 'the student: what was shown to him');
select is(tests.note('teacherT', 'n2', 'SA', 'Shown', true, false), 'ok', 'hidden again');
select is(tests.notes('studentSA', null), null, 'and he no longer sees it');
select is(tests.err(who, $$select public.delete_note(tests.id('n2'))$$), 'PT404', who || ' cannot delete it') from unnest(array['ownerA', 'teacherT2']) who;
select is(tests.err('teacherT', $$select public.delete_note(tests.id('n2'))$$), 'ok', 'the writer can');
select is(tests.notes('ownerA', 'SA'), 'Private', 'gone');
select ok(not exists (select 1 from public.audit_log where entity = 'note' and summary::text like '%Private%'), 'the text never reaches the audit log');

-- History is only added to -----------------------------------------------------------
select throws_ok('delete from public.exam_grade_changes', 'PT403', null, 'no deleting history');
select throws_ok('update public.exam_grade_changes set reason = ''other''', 'PT403', null, 'no rewriting history');
select throws_ok($$update public.exam_results set student_id = tests.id('S2') where student_id = tests.id('S1')$$, 'PT403', null, 'a grade does not move');

select * from finish();
rollback;
