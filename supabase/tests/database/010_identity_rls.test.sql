-- RLS: role × table × operation for the identity tables, including
-- cross-tenant (center A vs B) and teacher-in-two-centers cases.
begin;
set search_path = public, extensions;
select no_plan();
select tests.seed_world();

-- ===================================================================== anon
select tests.as_anon();
select throws_ok('select 1 from public.centers', '42501', null, 'anon: cannot read centers');
select throws_ok('select 1 from public.students', '42501', null, 'anon: cannot read students');
select throws_ok('select 1 from public.accounts', '42501', null, 'anon: cannot read accounts');
select throws_ok('select 1 from public.audit_log', '42501', null, 'anon: cannot read audit_log');
select throws_ok($$select public.register_student('X Y')$$, '42501', null, 'anon: cannot call register_student');

-- ================================================================== centers
select tests.as_user('ownerA');
select set_eq('select id from public.centers', array[tests.id('A')], 'ownerA: sees only center A');
select is(tests.rows_affected(format('update public.centers set name = %L where id = %L', 'A renamed', tests.id('A'))), 1,
  'ownerA: can rename own center');
select is(tests.rows_affected(format('update public.centers set name = %L where id = %L', 'hacked', tests.id('B'))), 0,
  'ownerA: cannot update center B');
select throws_ok(format('update public.centers set status = %L where id = %L', 'suspended', tests.id('A')),
  '42501', null, 'ownerA: cannot change own center status (column not granted)');
select throws_ok($$insert into public.centers (code, name) values ('zzzz', 'New')$$, '42501', null,
  'ownerA: cannot insert centers');
select throws_ok(format('delete from public.centers where id = %L', tests.id('A')), '42501', null,
  'ownerA: cannot delete centers');

select tests.as_user('staffA1');
select set_eq('select id from public.centers', array[tests.id('A')], 'staffA1: sees only center A');
select is(tests.rows_affected(format('update public.centers set name = %L where id = %L', 'x', tests.id('A'))), 0,
  'staffA1: cannot update center');

select tests.as_user('teacherT');
select set_eq('select id from public.centers', array[tests.id('A'), tests.id('B')], 'teacherT: sees both of his centers');
select is(tests.rows_affected(format('update public.centers set name = %L where id = %L', 'x', tests.id('A'))), 0,
  'teacherT: cannot update center');

select tests.as_user('teacherT2');
select is_empty('select id from public.centers', 'teacherT2 (no invitation accepted): sees no center');

select tests.as_user('studentSA');
select set_eq('select id from public.centers', array[tests.id('A')], 'studentSA: sees only own center');

select tests.as_user('admin');
select is_empty('select id from public.centers', 'admin without MFA (aal1): sees nothing');
select tests.as_user('admin', 'aal2');
select set_eq('select id from public.centers', array[tests.id('A'), tests.id('B')], 'admin aal2: sees all centers');

-- ================================================================= accounts
select tests.as_user('ownerA');
select set_eq('select user_id from public.accounts',
  array[tests.id('ownerA'), tests.id('staffA1'), tests.id('staffA2'), tests.id('staffA3'), tests.id('teacherT')],
  'ownerA: sees own account and members of center A only');
select throws_ok(format('update public.accounts set must_change_password = false where user_id = %L', tests.id('ownerA')),
  '42501', null, 'ownerA: cannot update accounts directly');

select tests.as_user('teacherT');
select set_eq('select user_id from public.accounts', array[tests.id('teacherT')], 'teacherT: sees only himself');
select tests.as_user('studentSA');
select set_eq('select user_id from public.accounts', array[tests.id('studentSA')], 'studentSA: sees only himself');
select tests.as_user('staffA1');
select set_eq('select user_id from public.accounts', array[tests.id('staffA1')], 'staffA1: sees only himself');
select tests.as_user('ownerB');
select ok(not exists (select 1 from public.accounts where user_id = tests.id('staffA1')),
  'ownerB: cannot see center A staff');

-- =========================================================== center_members
select tests.as_user('ownerA');
select is((select count(*)::int from public.center_members), 5, 'ownerA: sees the 5 members of center A');
select ok(not exists (select 1 from public.center_members where center_id = tests.id('B')),
  'ownerA: sees no member of center B');
select throws_ok(format($$insert into public.center_members (center_id, user_id, role) values (%L, %L, 'teacher')$$,
  tests.id('A'), tests.id('teacherT2')), '42501', null, 'ownerA: cannot insert members directly');
select tests.as_user('teacherT');
select set_eq('select center_id from public.center_members', array[tests.id('A'), tests.id('B')],
  'teacherT: sees his own two memberships');

-- ======================================================== staff_permissions
select tests.as_user('ownerA');
select lives_ok(format($$insert into public.staff_permissions (center_id, user_id, permission) values (%L, %L, 'payments.collect')$$,
  tests.id('A'), tests.id('staffA1')), 'ownerA: grants a permission to own staff');
select throws_ok(format($$insert into public.staff_permissions (center_id, user_id, permission) values (%L, %L, 'payments.collect')$$,
  tests.id('B'), tests.id('staffB1')), '42501', null, 'ownerA: cannot grant in center B');
select throws_ok(format($$insert into public.staff_permissions (center_id, user_id, permission) values (%L, %L, 'payments.collect')$$,
  tests.id('A'), tests.id('teacherT')), '42501', null, 'ownerA: cannot grant staff permissions to a teacher');
select is(tests.rows_affected(format('delete from public.staff_permissions where center_id = %L', tests.id('B'))), 0,
  'ownerA: cannot revoke center B permissions');
select ok(exists (select 1 from public.audit_log where action = 'staff_permission.grant' and center_id = tests.id('A')),
  'grant is written to the audit log');

select tests.as_user('staffA1');
select throws_ok(format($$insert into public.staff_permissions (center_id, user_id, permission) values (%L, %L, 'cashbox.manage')$$,
  tests.id('A'), tests.id('staffA1')), '42501', null, 'staffA1: cannot grant himself permissions');
select set_eq('select permission::text from public.staff_permissions',
  array['students.read', 'payments.collect'], 'staffA1: sees only his own permissions');

-- ================================================================= teachers
select tests.as_user('ownerA');
select set_eq('select user_id from public.teachers', array[tests.id('teacherT')], 'ownerA: sees only teachers of center A');
select tests.as_user('ownerB');
select set_eq('select user_id from public.teachers', array[tests.id('teacherT')], 'ownerB: sees only teachers of center B');
select tests.as_user('staffA1');
select is_empty('select user_id from public.teachers', 'staffA1: no access to teachers directory');
select tests.as_user('teacherT2');
select set_eq('select user_id from public.teachers', array[tests.id('teacherT2')], 'teacherT2: sees only himself');
select tests.as_user('admin', 'aal2');
select is((select count(*)::int from public.teachers), 2, 'admin aal2: sees all teachers');
select tests.as_user('teacherT');
select throws_ok(format('update public.teachers set phone = %L where user_id = %L', '01111111111', tests.id('teacherT')),
  '42501', null, 'teacherT: no direct update on teachers');

-- ================================================================= students
select tests.as_user('ownerA');
select set_eq('select id from public.students', array[tests.id('SA')], 'ownerA: sees only center A students');
select tests.as_user('staffA1');
select set_eq('select id from public.students', array[tests.id('SA')], 'staffA1 (students.read): sees center A students');
select is(tests.rows_affected(format('update public.students set full_name = %L where id = %L', 'X Y', tests.id('SA'))), 0,
  'staffA1 (no students.write): cannot update');
select tests.as_user('staffA3');
select is_empty('select id from public.students', 'staffA3 (no permission): sees no students');
select tests.as_user('staffA2');
select is(tests.rows_affected(format('update public.students set full_name = %L where id = %L', 'Student SA2', tests.id('SA'))), 1,
  'staffA2 (students.write): updates a center A student');
select is(tests.rows_affected(format('update public.students set full_name = %L where id = %L', 'hacked', tests.id('SB'))), 0,
  'staffA2: cannot update a center B student');
select throws_ok(format('update public.students set student_number = 5 where id = %L', tests.id('SA')), '42501', null,
  'staffA2: student_number is not updatable');
select throws_ok(format($$insert into public.students (center_id, student_number, full_name) values (%L, 77, 'X Y')$$, tests.id('A')),
  '42501', null, 'staffA2: no direct insert (must use register_student)');
select tests.as_user('teacherT');
select is_empty('select id from public.students', 'teacherT: sees no students until enrollments exist');
select tests.as_user('studentSA');
select set_eq('select id from public.students', array[tests.id('SA')], 'studentSA: sees only his own record');
select tests.as_user('admin', 'aal2');
select is_empty('select id from public.students', 'admin: no direct access to student personal data');

-- ============================================================ feature_flags
select tests.as_user('studentSA');
select set_eq('select key from public.feature_flags', array['whatsapp', 'ai_calls'], 'everyone signed in sees global flags');
select tests.as_user('ownerA');
select throws_ok(format($$insert into public.feature_flags (center_id, key, enabled) values (%L, 'whatsapp', true)$$, tests.id('A')),
  '42501', null, 'ownerA: cannot set feature flags');
select tests.as_user('admin');
select throws_ok(format($$insert into public.feature_flags (center_id, key, enabled) values (%L, 'whatsapp', true)$$, tests.id('A')),
  '42501', null, 'admin without MFA: cannot set feature flags');
select tests.as_user('admin', 'aal2');
select lives_ok(format($$insert into public.feature_flags (center_id, key, enabled) values (%L, 'whatsapp', true)$$, tests.id('A')),
  'admin aal2: sets a center flag');
select tests.as_user('ownerB');
select ok(not exists (select 1 from public.feature_flags where center_id = tests.id('A')), 'ownerB: cannot see center A flags');

-- ================================================================ audit_log
select tests.as_user('ownerA');
select ok((select count(*) from public.audit_log) > 0, 'ownerA: sees audit rows of center A');
select ok(not exists (select 1 from public.audit_log where center_id is distinct from tests.id('A')),
  'ownerA: sees only center A audit rows');
select ok(exists (select 1 from public.audit_log where action = 'student.update'
                  and summary -> 'fields' ? 'full_name' and summary::text not like '%Student SA2%'),
  'student update audited with field names only (no personal values)');
select throws_ok($$insert into public.audit_log (action, entity) values ('x.y', 'x')$$, '42501', null,
  'ownerA: cannot write audit_log');
select throws_ok('delete from public.audit_log', '42501', null, 'ownerA: cannot delete audit_log');
select tests.as_user('staffA1');
select is_empty('select id from public.audit_log', 'staff: no audit access');
select tests.as_user('ownerB');
select ok(not exists (select 1 from public.audit_log where center_id = tests.id('A')), 'ownerB: cannot see center A audit');
select tests.as_user('admin', 'aal2');
select ok(exists (select 1 from public.audit_log where center_id = tests.id('A')), 'admin aal2: sees all audit rows');

-- ====================================================== suspension cut-off
select tests.as_user('ownerA');
select throws_ok(format($$select public.admin_set_center_status(%L, 'suspended')$$, tests.id('A')), 'PT403', null,
  'ownerA: cannot suspend');
select tests.as_user('admin');
select throws_ok(format($$select public.admin_set_center_status(%L, 'suspended')$$, tests.id('A')), 'PT403', null,
  'admin aal1: cannot suspend');
select tests.as_user('admin', 'aal2');
select lives_ok(format($$select public.admin_set_center_status(%L, 'suspended')$$, tests.id('A')), 'admin aal2: suspends center A');
select tests.as_user('ownerA');
select is_empty('select id from public.centers', 'suspended center: owner sees nothing');
select tests.as_user('staffA1');
select is_empty('select id from public.students', 'suspended center: staff sees no students');
select tests.as_user('teacherT');
select set_eq('select id from public.centers', array[tests.id('B')], 'suspended center A: teacher still sees center B');
select tests.as_user('studentSA');
select is_empty('select id from public.centers', 'suspended center: student sees nothing');

-- ===================================================== disabled account
select tests.as_user('admin', 'aal2');
select lives_ok(format('select public.admin_set_account_disabled(%L, true)', tests.id('teacherT')), 'admin aal2: disables teacher T');
select throws_ok(format('select public.admin_set_account_disabled(%L, true)', tests.id('admin')), 'PT404', null,
  'admin cannot disable a platform admin through the API');
select tests.as_user('teacherT');
select is_empty('select id from public.centers', 'disabled teacher: sees no center');

select * from finish();
rollback;
