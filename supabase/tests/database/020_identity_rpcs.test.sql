-- RPCs: authorization, validation and side effects.
begin;
set search_path = public, extensions;
select no_plan();
select tests.seed_world();

-- ========================================================== register_student
select tests.as_user('staffA1');
select throws_ok($$select * from public.register_student('Ali Hassan')$$, 'PT403', null,
  'staff without students.write cannot register');
select tests.as_user('teacherT');
select throws_ok($$select * from public.register_student('Ali Hassan')$$, 'PT403', null, 'teacher cannot register');
select tests.as_user('studentSA');
select throws_ok($$select * from public.register_student('Ali Hassan')$$, 'PT403', null, 'student cannot register');
select tests.as_user('admin', 'aal2');
select throws_ok($$select * from public.register_student('Ali Hassan')$$, 'PT403', null, 'admin cannot register');

select tests.as_user('staffA2');
create temp table r1 on commit drop as select * from public.register_student('Ali Hassan', 'Grade 1', '01012345678');
select is((select student_number from r1), 1::bigint, 'first auto number is 1');
select matches((select activation_code from r1), '^[0-9A-HJKMNP-TV-Z]{4}-[0-9A-HJKMNP-TV-Z]{4}$',
  'activation code is shown once as XXXX-XXXX');
select ok((select activation_expires_at from r1) between now() + interval '29 days' and now() + interval '31 days',
  'activation code expires in 30 days');
create temp table r2 on commit drop as select * from public.register_student('Mona Adel');
grant select on r1, r2 to postgres, service_role, authenticated;
select is((select student_number from r2), 2::bigint, 'second auto number is 2');
select lives_ok($$select * from public.register_student('Custom Number', null, null, 500)$$, 'custom number accepted');
select throws_ok($$select * from public.register_student('Dup Number', null, null, 500)$$, 'PT409', null,
  'duplicate custom number rejected');
select throws_ok($$select * from public.register_student('Taken Number', null, null, 1001)$$, 'PT409', null,
  'number already used in the same center rejected');
select tests.as_user('staffB1');
select lives_ok($$select * from public.register_student('Other Center Same Number', null, null, 500)$$,
  'the same number is free in another center');
select tests.as_user('staffA2');
select throws_ok($$select * from public.register_student('X')$$, 'PT422', null, 'name too short rejected');
select throws_ok($$select * from public.register_student('Valid Name', null, 'abc')$$, 'PT422', null, 'bad phone rejected');
select is((select center_id from public.students where id = (select student_id from r1)), tests.id('A'),
  'student registered in the caller''s center');

select tests.as_postgres();
select ok(not exists (select 1 from public.audit_log where action = 'student.register'
                      and summary::text ~ '(Ali|Hassan|0101)'), 'register audit has no personal data');
select ok((select code_hash from private.student_activation_codes where student_id = (select student_id from r1))
          <> (select replace(activation_code, '-', '') from r1), 'activation code stored only as a hash');

-- =========================================================== activation flow
select tests.as_service();
select is(public.svc_check_activation('centera', 1, (select activation_code from r1)), (select student_id from r1),
  'right center + number + code passes');
select is(public.svc_check_activation('CENTERA', 1, lower((select activation_code from r1))), (select student_id from r1),
  'center code and activation code are case-insensitive');
select is(public.svc_check_activation('centera', 1, 'AAAA-AAAA'), null, 'wrong code fails');
select is(public.svc_check_activation('centerb', 1, (select activation_code from r1)), null, 'right code, wrong center fails');
select is(public.svc_check_activation('centera', 2, (select activation_code from r1)), null,
  'code of another student fails');
select is(public.svc_check_activation('centera', 1001, 'AAAA-AAAA'), null, 'already-activated student fails');

select tests.as_postgres();
select tests.create_user('newStudent');
select tests.as_service();
select ok(public.svc_complete_activation((select student_id from r1), tests.id('newStudent'), (select activation_code from r1)),
  'activation completes');
select ok(not public.svc_complete_activation((select student_id from r1), tests.id('newStudent'), (select activation_code from r1)),
  'activation cannot be repeated');
select is(public.svc_check_activation('centera', 1, (select activation_code from r1)), null, 'used code no longer works');
select is((select kind from public.svc_account_info(tests.id('newStudent'))), 'student'::public.app_role,
  'activated student has a student account');

-- Expired code
select tests.as_postgres();
update private.student_activation_codes set expires_at = now() - interval '1 minute'
where student_id = (select student_id from r2);
select tests.as_service();
select is(public.svc_check_activation('centera', 2, (select activation_code from r2)), null, 'expired code fails');

-- Center without activation codes (owner disabled the requirement)
select tests.as_user('ownerA');
select is(tests.rows_affected(format('update public.centers set require_activation_code = false where id = %L', tests.id('A'))), 1,
  'owner can disable activation codes');
select tests.as_service();
select is(public.svc_check_activation('centera', 2, null), (select student_id from r2),
  'no code needed when the center disabled the requirement');

-- regenerate
select tests.as_user('staffA2');
select lives_ok(format('select * from public.regenerate_activation_code(%L)', (select student_id from r2)),
  'new activation code for a non-activated student');
select throws_ok(format('select * from public.regenerate_activation_code(%L)', tests.id('SA')), 'PT404', null,
  'no new code for an activated student');
select throws_ok(format('select * from public.regenerate_activation_code(%L)', tests.id('SB')), 'PT404', null,
  'no new code for another center''s student');

-- ============================================================ teacher lookup
select tests.as_postgres();
create temp table tcode on commit drop as select teacher_code from public.teachers where user_id = tests.id('teacherT2');
grant select on tcode to authenticated;
select ok(private.crockford_check_char(left((select teacher_code from tcode), 9)) = right((select teacher_code from tcode), 1),
  'teacher code carries a valid check character');

select tests.as_user('ownerA');
select is(public.lookup_teacher_by_code((select teacher_code from tcode)), 'Teacher T2', 'owner finds a teacher by code');
select is(public.lookup_teacher_by_code(lower((select teacher_code from tcode))), 'Teacher T2', 'lookup is case-insensitive');
select is(public.lookup_teacher_by_code('0000000000'), null, 'unknown code returns null');
select tests.as_user('staffA1');
select throws_ok($$select public.lookup_teacher_by_code('0000000000')$$, 'PT403', null,
  'staff without teachers.invite cannot look up');
select tests.as_user('teacherT');
select throws_ok($$select public.lookup_teacher_by_code('0000000000')$$, 'PT403', null, 'teacher cannot look up');

select tests.as_user('ownerB');
select lives_ok($$select count(public.lookup_teacher_by_code('0000000000')) from generate_series(1, 20)$$, '20 lookups allowed');
select throws_ok($$select public.lookup_teacher_by_code('0000000000')$$, 'PT429', null, '21st lookup in an hour is rate limited');

-- ============================================================ service RPCs
select tests.as_user('ownerA');
select throws_ok($$select public.svc_resolve_username('owner.a')$$, '42501', null, 'authenticated cannot call svc_*');
select throws_ok($$select public.svc_rate_limit_hit('x', 1, 1, 1)$$, '42501', null, 'authenticated cannot touch rate limits');
select tests.as_anon();
select throws_ok($$select public.svc_check_activation('centera', 1, 'x')$$, '42501', null, 'anon cannot call svc_*');

select tests.as_service();
select is((select active from public.svc_resolve_username('OWNER.A ')), true, 'username lookup is normalized');
select is((select kind from public.svc_resolve_username('teacher.t')), 'teacher'::public.app_role, 'teacher resolves');
select is_empty($$select * from public.svc_resolve_username('nobody')$$, 'unknown username resolves to nothing');
select is((select active from public.svc_resolve_student('centerb', 1001)), true, 'student resolves by center code + number');

-- Rate limiting with exponential lockout
select is((select allowed from public.svc_rate_limit_hit('t:bucket', 2, 60, 30)), true, 'hit 1 allowed');
select is((select allowed from public.svc_rate_limit_hit('t:bucket', 2, 60, 30)), true, 'hit 2 allowed');
select is((select allowed from public.svc_rate_limit_hit('t:bucket', 2, 60, 30)), false, 'hit 3 locks');
select ok(public.svc_rate_limit_locked('t:bucket') between 1 and 30, 'first lock lasts the base duration');
select tests.as_postgres();
update private.rate_limits set locked_until = now() - interval '1 second' where bucket = 't:bucket';
select tests.as_service();
select is((select allowed from public.svc_rate_limit_hit('t:bucket', 2, 60, 30)), true, 'allowed again after the lock');
select is((select allowed from public.svc_rate_limit_hit('t:bucket', 2, 60, 30)), true, 'hit allowed');
select is((select allowed from public.svc_rate_limit_hit('t:bucket', 2, 60, 30)), false, 'locks again');
select ok(public.svc_rate_limit_locked('t:bucket') between 31 and 60, 'second lock is twice as long');

-- Suspended center blocks owner login resolution
select tests.as_postgres();
update public.centers set status = 'suspended' where id = tests.id('B');
select tests.as_service();
select is((select active from public.svc_resolve_username('owner.b')), false, 'owner of a suspended center cannot sign in');
select is((select active from public.svc_resolve_username('teacher.t')), true, 'teacher of a suspended center still can');
select is((select active from public.svc_resolve_student('centerb', 1001)), false, 'student of a suspended center cannot');
select tests.as_postgres();
update public.centers set status = 'active' where id = tests.id('B');

-- ============================================== svc_create_center / staff
select tests.as_postgres();
select tests.create_user('newOwner');
select tests.create_user('newStaff');
select tests.as_service();
select throws_ok(format($$select * from public.svc_create_center(%L, null, 'Bad', %L, 'new.owner', 'N O')$$,
  tests.id('ownerA'), tests.id('newOwner')), 'PT403', null, 'only a platform admin can create a center');
select throws_ok(format($$select * from public.svc_create_center(%L, 'centera', 'Dup', %L, 'new.owner', 'N O')$$,
  tests.id('admin'), tests.id('newOwner')), 'PT409', null, 'duplicate center code rejected');
create temp table c1 on commit drop as
  select * from public.svc_create_center(tests.id('admin'), null, 'New Center', tests.id('newOwner'), 'New.Owner', 'New Owner');
select matches((select center_code from c1), '^[0-9]{6}$', 'auto center code is 6 digits');
select is((select must_change_password from public.svc_account_info(tests.id('newOwner'))), true,
  'new owner must change password on first login');
select is((select username from public.svc_account_info(tests.id('newOwner'))), 'new.owner', 'username stored lowercase');

select throws_ok(format($$select public.svc_create_staff(%L, %L, 'new.staff', 'N S', array['students.read']::public.staff_permission[])$$,
  tests.id('staffA2'), tests.id('newStaff')), 'PT403', null, 'staff cannot create staff');
select is(public.svc_create_staff(tests.id('newOwner'), tests.id('newStaff'), 'new.staff', 'New Staff',
  array['students.read', 'payments.collect']::public.staff_permission[]), (select center_id from c1),
  'owner creates staff in own center');
select tests.as_postgres();
select is((select count(*)::int from public.staff_permissions where user_id = tests.id('newStaff')), 2, 'staff permissions saved');

-- ======================================================== reset authority
select tests.as_service();
select is((select allowed from public.svc_can_reset_password(tests.id('ownerA'), false, tests.id('staffA1'))), true, 'owner → own staff');
select is((select allowed from public.svc_can_reset_password(tests.id('ownerA'), false, tests.id('studentSA'))), false, 'owner → own student: admin only');
select is((select allowed from public.svc_can_reset_password(tests.id('admin'), true, tests.id('studentSA'))), true, 'admin aal2 → student');
select is((select allowed from public.svc_can_reset_password(tests.id('admin'), false, tests.id('studentSA'))), false, 'admin aal1 → student: denied');
select is((select allowed from public.svc_can_reset_password(tests.id('teacherT'), false, tests.id('studentSA'))), false, 'teacher → student');
select throws_ok($$insert into public.staff_permissions (center_id, user_id, permission) values (tests.id('A'), tests.id('staffA3'), 'students.reset_password')$$, '23514', null, 'the retired permission cannot be granted');
select is((select allowed from public.svc_can_reset_password(tests.id('ownerA'), false, tests.id('studentSB'))), false, 'owner → other center student');
select is((select allowed from public.svc_can_reset_password(tests.id('ownerA'), false, tests.id('ownerB'))), false, 'owner → other owner');
select is((select allowed from public.svc_can_reset_password(tests.id('ownerA'), false, tests.id('teacherT'))), false, 'owner → teacher (global account)');
select is((select allowed from public.svc_can_reset_password(tests.id('staffA2'), false, tests.id('studentSA'))), false, 'staff → student: admin only');
select is((select allowed from public.svc_can_reset_password(tests.id('staffA2'), false, tests.id('staffA1'))), false, 'staff → other staff');
select is((select allowed from public.svc_can_reset_password(tests.id('staffA1'), false, tests.id('studentSA'))), false, 'staff without write → student');
select is((select allowed from public.svc_can_reset_password(tests.id('admin'), true, tests.id('ownerA'))), true, 'admin aal2 → owner');
select is((select allowed from public.svc_can_reset_password(tests.id('admin'), false, tests.id('ownerA'))), false, 'admin aal1 → denied');
select is((select allowed from public.svc_can_reset_password(tests.id('ownerA'), false, tests.id('admin'))), false, 'nobody resets an admin');
select is((select allowed from public.svc_can_reset_password(tests.id('ownerA'), false, tests.id('ownerA'))), false, 'self reset goes through change-password');

-- ====================================================== access token hook
select tests.as_postgres();
select is(private.custom_access_token_hook(jsonb_build_object('user_id', tests.id('staffA1'), 'claims', '{"sub":"x"}'::jsonb))
          -> 'claims' ->> 'app_role', 'center_staff', 'hook adds app_role');
select is(private.custom_access_token_hook(jsonb_build_object('user_id', tests.id('staffA1'), 'claims', '{}'::jsonb))
          -> 'claims' ->> 'center_id', tests.id('A')::text, 'hook adds center_id for staff');
select is(private.custom_access_token_hook(jsonb_build_object('user_id', tests.id('studentSB'), 'claims', '{}'::jsonb))
          -> 'claims' ->> 'center_id', tests.id('B')::text, 'hook adds center_id for students');
select ok(not (private.custom_access_token_hook(jsonb_build_object('user_id', tests.id('teacherT'), 'claims', '{}'::jsonb))
          -> 'claims' ? 'center_id'), 'teachers get no single center claim');
select is(private.custom_access_token_hook(jsonb_build_object('user_id', gen_random_uuid(), 'claims', '{"sub":"x"}'::jsonb))
          -> 'claims', '{"sub":"x"}'::jsonb, 'unknown user: claims unchanged');
select ok(not has_function_privilege('authenticated', 'private.custom_access_token_hook(jsonb)', 'EXECUTE'),
  'clients cannot call the hook');

-- =================================================== audit partitions
select ok(to_regclass(format('private.audit_log_y%sm%s', to_char(now(), 'YYYY'), to_char(now(), 'MM'))) is not null,
  'current month audit partition exists');
select ok(to_regclass(format('private.audit_log_y%sm%s', to_char(now() + interval '3 months', 'YYYY'),
  to_char(now() + interval '3 months', 'MM'))) is not null, 'partition 3 months ahead exists');
select ok(exists (select 1 from cron.job where jobname = 'ensure-monthly-partitions'), 'partition cron job scheduled');
select tests.as_user('ownerA');
select throws_ok(format('select 1 from private.audit_log_y%sm%s', to_char(now(), 'YYYY'), to_char(now(), 'MM')),
  '42501', null, 'partitions are not readable directly');

-- ============================================ passwords only through us
select tests.as_postgres();
select throws_ok(format('update auth.users set encrypted_password = %L where id = %L', 'x', tests.id('teacherT')),
  'PT403', null, 'a password does not change without a permit');
select throws_ok(format('update auth.users set email = %L where id = %L', 'x@y.invalid', tests.id('teacherT')),
  'PT403', null, 'a login never changes');
select tests.as_user('ownerA');
select throws_ok(format('select public.svc_permit_password_change(%L)', tests.id('ownerA')), '42501', null, 'clients cannot give the permit');
select tests.as_service();
select public.svc_permit_password_change(tests.id('teacherT'));
select tests.as_postgres();
select throws_ok(format('update auth.users set encrypted_password = %L where id = %L', 'x', tests.id('staffA1')),
  'PT403', null, 'a permit is for one user');
select lives_ok(format('update auth.users set encrypted_password = %L where id = %L', 'x', tests.id('teacherT')), 'with a permit it changes');
select throws_ok(format('update auth.users set encrypted_password = %L where id = %L', 'y', tests.id('teacherT')),
  'PT403', null, 'a permit works once');
insert into private.rate_limits (bucket, hits, lock_count) values ('login-ip:t', 5, 12), ('login-acct:t', 5, 12);
select ok((select retry_after_seconds <= 900 from private.rate_limit_hit('login-ip:t', 1, '1 hour', '5 minutes')), 'a shared address opens again soon');
select is((select retry_after_seconds from private.rate_limit_hit('login-acct:t', 1, '1 hour', '5 minutes')), 86400, 'an account locks for up to a day');

-- ============================================ bootstrap, ban, sessions
select tests.as_postgres();
select tests.create_user('admin2');
select tests.as_service();
select throws_ok(format('select public.svc_bootstrap_admin(%L, %L, %L)', tests.id('admin2'), 'second.admin', 'Second'),
  'PT409', null, 'bootstrap refuses when an admin already exists');
select tests.as_user('ownerA');
select throws_ok(format('select public.svc_bootstrap_admin(%L, %L, %L)', tests.id('ownerA'), 'x.admin', 'X'),
  '42501', null, 'clients cannot bootstrap an admin');

select tests.as_postgres();
insert into auth.sessions (id, user_id) values
  (md5('sessT1')::uuid, tests.id('teacherT')), (md5('sessT2')::uuid, tests.id('teacherT')),
  (md5('sessS1')::uuid, tests.id('staffA1')), (md5('sessS2')::uuid, tests.id('staffA1'));
select tests.as_service();
select public.svc_revoke_sessions(tests.id('staffA1'), md5('sessS1')::uuid);
select tests.as_postgres();
select is((select array_agg(id) from auth.sessions where user_id = tests.id('staffA1')), array[md5('sessS1')::uuid],
  'revoke keeps only the current session');

select tests.as_user('admin', 'aal2');
select public.admin_set_account_disabled(tests.id('teacherT'), true);
select tests.as_postgres();
select is((select banned_until from auth.users where id = tests.id('teacherT')), 'infinity'::timestamptz,
  'disabling bans the auth user');
select is((select count(*)::int from auth.sessions where user_id = tests.id('teacherT')), 0,
  'disabling revokes all sessions');
select tests.as_user('admin', 'aal2');
select public.admin_set_account_disabled(tests.id('teacherT'), false);
select tests.as_postgres();
select is((select banned_until from auth.users where id = tests.id('teacherT')), null, 'enabling lifts the ban');

select * from finish();
rollback;
