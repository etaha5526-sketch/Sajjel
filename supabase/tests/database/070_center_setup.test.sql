-- Center setup (step 8): staff access, groups, timetable.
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
create temp table s on commit drop as select public.save_subject('Physics', null, tests.id('teacherT')) as id;
create temp table s2 on commit drop as select public.save_subject('Maths', null, tests.id('teacherT')) as id;
grant select on s, s2 to public;
create temp table g on commit drop as
  select public.save_subject_group((select id from s), 'Sat') as a, public.save_subject_group((select id from s), 'Sun') as b;
grant select on g to public;

-- Who may do what
create temp table calls (area text, sql text);
insert into calls values
  ('staff', $$select public.set_staff_permissions(tests.id('staffA1'), '{}')$$),
  ('staff', $$select public.set_staff_disabled(tests.id('staffA1'), true)$$),
  ('catalog', $$select public.save_subject_group((select id from s), 'X')$$),
  ('catalog', $$select public.archive_subject_group((select b from g))$$),
  ('catalog', $$select public.add_schedule_slot((select id from s), 0, '10:00', 60)$$),
  ('catalog', $$select public.remove_schedule_slot(gen_random_uuid())$$);
select tests.as_postgres();
delete from public.staff_permissions where user_id = tests.id('staffA1');
select is(tests.err(w, sql), 'PT403', w || ' refused: ' || sql)
from calls, unnest(array['staffA1', 'teacherT', 'studentSA', 'admin']) w;
select is(tests.err('anon', sql), '42501', 'anon refused: ' || sql) from calls;
select ok(tests.err('ownerB', sql) in ('PT404'), 'another center refused: ' || sql) from calls;
insert into public.staff_permissions (center_id, user_id, permission) values (tests.id('A'), tests.id('staffA1'), 'catalog.manage');
select is(tests.err('staffA1', sql), 'PT403', 'catalog staff cannot manage staff: ' || sql) from calls where area = 'staff';
select is(tests.err('staffA1', $$select public.save_subject_group((select id from s), 'By staff')$$), 'ok', 'catalog staff manages groups');

-- Permissions replace the whole set
select tests.as_user('ownerA');
select lives_ok($$select public.set_staff_permissions(tests.id('staffA1'), '{students.read,payments.collect}')$$, 'set permissions');
select set_eq($$select permission from public.staff_permissions where user_id = tests.id('staffA1')$$,
  $$values ('students.read'::public.staff_permission), ('payments.collect')$$, 'exactly the new set');
select throws_ok($$select public.set_staff_permissions(tests.id('staffA1'), null)$$, 'PT422', null, 'null set');
select throws_ok($$select public.set_staff_permissions(tests.id('staffA1'), '{students.reset_password}')$$, '23514', null, 'retired key');
select throws_ok($$select public.set_staff_permissions(tests.id('teacherT'), '{students.read}')$$, 'PT404', null, 'a teacher is not staff');
select throws_ok($$select public.set_staff_disabled(tests.id('ownerA'), true)$$, 'PT404', null, 'an owner cannot lock himself');

-- Locking a staff account
select tests.as_postgres();
insert into auth.sessions (id, user_id, created_at, updated_at) values (gen_random_uuid(), tests.id('staffA1'), now(), now());
select tests.as_user('ownerA');
select lives_ok($$select public.set_staff_disabled(tests.id('staffA1'), true)$$, 'lock');
select tests.as_postgres();
select is((select count(*)::int from auth.sessions where user_id = tests.id('staffA1')), 0, 'signed out');
select is((select active from public.svc_resolve_username((select username from public.accounts where user_id = tests.id('staffA1')))), false, 'cannot sign in');
select tests.as_user('staffA1');
select is_empty($$select id from public.students$$, 'reads nothing');
select tests.as_user('ownerA');
select lives_ok($$select public.set_staff_disabled(tests.id('staffA1'), false)$$, 'unlock');
select tests.as_user('admin', 'aal2');
select lives_ok($$select public.admin_set_account_disabled(tests.id('staffA1'), true)$$, 'the platform locks him');
select tests.as_user('ownerA');
select throws_ok($$select public.set_staff_disabled(tests.id('staffA1'), false)$$, 'PT403', null, 'the owner cannot lift a platform lock');
select lives_ok($$select public.set_staff_disabled(tests.id('staffA1'), true)$$, 'locking again changes nothing');
select throws_ok($$select public.set_staff_disabled(tests.id('staffA1'), false)$$, 'PT403', null, 'and does not take the lock over');

-- Groups
select throws_ok($$select public.save_subject_group((select id from s), ' ')$$, 'PT422', null, 'empty name');
select throws_ok($$select public.save_subject_group((select id from s), 'sat')$$, '23505', null, 'repeated name');
select lives_ok($$select public.save_subject_group((select id from s), 'Saturday', (select a from g))$$, 'rename');
select throws_ok($$select public.save_subject_group((select id from s2), 'X', (select a from g))$$, 'PT404', null, 'group of another subject');

-- Timetable
select is((select teacher_busy from public.add_schedule_slot((select id from s), 6, '16:00', 120, (select a from g))), false, 'first time');
select throws_ok($$select public.add_schedule_slot((select id from s), 6, '17:00', 60, (select a from g))$$, 'PT409', null, 'same group twice at once');
select throws_ok($$select public.add_schedule_slot((select id from s), 6, '15:30', 60)$$, 'PT409', null, 'whole subject over a group');
select is((select teacher_busy from public.add_schedule_slot((select id from s), 6, '18:00', 60, (select a from g))), false, 'back to back is fine');
select is((select teacher_busy from public.add_schedule_slot((select id from s2), 6, '17:59', 60)), true, 'teacher busy is reported');
select is((select teacher_busy from public.add_schedule_slot((select id from s), 6, '23:30', 60, (select b from g))), false, 'over midnight');
select is((select teacher_busy from public.add_schedule_slot((select id from s2), 0, '00:15', 30)), true, 'Saturday night reaches Sunday');
select throws_ok(format($$select public.add_schedule_slot((select id from s), %s, %L, %s)$$, d, t, m), 'PT422', null, 'invalid time')
from (values ('7', '10:00', '60'), ('1', '10:00', '10'), ('1', '10:00', '481'), ('null', '10:00', '60')) x (d, t, m);
select throws_ok($$select public.add_schedule_slot((select id from s2), 1, '10:00', 60, (select a from g))$$, 'PT404', null, 'group of another subject');
select lives_ok($$select public.remove_schedule_slot((select id from public.schedule_slots where subject_id = (select id from s2) and weekday = 0))$$, 'remove a time');

select tests.as_user('teacherT');
select is((select count(*)::int from public.schedule_slots), 4, 'the teacher sees his timetable');
select tests.as_user('ownerB');
select is_empty($$select id from public.schedule_slots$$, 'another center does not');

-- Archiving
select tests.as_postgres();
insert into public.enrollments (center_id, student_id, subject_id, group_id)
select tests.id('A'), st.id, (select id from s), (select a from g) from public.students st where st.center_id = tests.id('A');
select tests.as_user('ownerA');
select throws_ok($$select public.archive_subject_group((select a from g))$$, 'PT409', null, 'group with students stays');
select lives_ok($$select public.archive_subject_group((select b from g))$$, 'empty group goes');
select is((select count(*)::int from public.schedule_slots where group_id = (select b from g)), 0, 'with its times');
select lives_ok($$select public.archive_subject((select id from s))$$, 'archive the subject');
select is((select count(*)::int from public.schedule_slots where subject_id = (select id from s)), 0, 'it leaves the timetable');
select ok((select count(*) from public.audit_log where action in ('group.save', 'group.archive', 'schedule.add', 'schedule.remove', 'account.disable')) >= 9, 'changes are audited');

select * from finish();
rollback;
