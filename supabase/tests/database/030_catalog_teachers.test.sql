-- Catalog, teacher invitations/agreements, enrollments, guardians:
-- business rules, permission matrix and cross-tenant isolation.
begin;
set search_path = public, extensions;
select no_plan();
select tests.seed_world();

-- Remembers an id returned by an RPC (callable from any test role).
create function tests.remember(p_key text, p_id uuid) returns uuid
language sql security definer as $$ insert into tests.fx values (p_key, p_id) returning id $$;
create function tests.code(p_key text) returns text
language sql security definer as $$ select teacher_code from public.teachers where user_id = tests.id(p_key) $$;
grant execute on all functions in schema tests to anon, authenticated, service_role;

select tests.as_postgres();
insert into public.staff_permissions (center_id, user_id, permission) values
  (tests.id('A'), tests.id('staffA3'), 'catalog.manage'),
  (tests.id('A'), tests.id('staffA3'), 'teachers.invite'),
  (tests.id('B'), tests.id('staffB1'), 'guardians.manage');

-- ================================================================= subjects
select tests.as_user('ownerA');
select ok(tests.remember('phyA', public.save_subject('Physics', 'G3', tests.id('teacherT'))) is not null, 'ownerA: creates a subject');
select tests.as_user('staffA3');
select ok(tests.remember('chemA', public.save_subject('Chemistry', 'G3')) is not null, 'staff with catalog.manage: creates a subject');
select throws_ok($$select public.save_subject(' physics ', 'G3', tests.id('teacherT'))$$, '23505', null, 'duplicate active subject refused');
select throws_ok($$select public.save_subject('X')$$, 'PT422', null, 'short name refused');
select throws_ok($$select public.save_subject('Maths', null, tests.id('teacherT2'))$$, 'PT404', null, 'non-member teacher refused');
select throws_ok($$select public.save_subject('Maths', null, tests.id('staffA1'))$$, 'PT404', null, 'staff cannot be a subject teacher');
select tests.as_user('ownerB');
select ok(tests.remember('phyB', public.save_subject('Physics', 'G3', tests.id('teacherT'))) is not null, 'ownerB: same subject name in another center');
select throws_ok($$select public.save_subject('Stolen', null, null, tests.id('phyA'))$$, 'PT404', null, 'ownerB: cannot edit center A subject');
select throws_ok($$select public.archive_subject(tests.id('phyA'))$$, 'PT404', null, 'ownerB: cannot archive center A subject');
select throws_ok($$select public.set_subject_price(tests.id('phyA'), 'per_session', 5000)$$, 'PT404', null, 'ownerB: cannot price center A subject');
select tests.as_user('staffA1');
select throws_ok($$select public.save_subject('Biology')$$, 'PT403', null, 'staff without catalog.manage: refused');
select tests.as_user('teacherT');
select throws_ok($$select public.save_subject('Biology')$$, 'PT403', null, 'teacher: refused');
select tests.as_user('studentSA');
select throws_ok($$select public.save_subject('Biology')$$, 'PT403', null, 'student: refused');
select tests.as_user('admin', 'aal2');
select throws_ok($$select public.save_subject('Biology')$$, 'PT403', null, 'admin: refused (center data)');

-- =================================================================== prices
select tests.as_user('ownerA');
select ok(tests.remember('price1', public.set_subject_price(tests.id('phyA'), 'per_session', 5000)) is not null, 'sets a per-session price');
select is(public.set_subject_price(tests.id('phyA'), 'per_session', 5000), tests.id('price1'), 'same price again changes nothing');
select ok(public.set_subject_price(tests.id('phyA'), 'per_session', 6000) <> tests.id('price1'), 'a new price is a new row');
select is((select amount_piasters from public.subject_prices where id = tests.id('price1')), 5000::bigint, 'old price row keeps its amount');
select is((select count(*)::int from public.subject_prices where subject_id = tests.id('phyA') and valid_to is null), 1, 'one current price per option');
select ok(public.set_subject_price(tests.id('phyA'), 'session_bundle', 20000, 5, 30) is not null, 'bundle price');
select ok(public.set_subject_price(tests.id('phyA'), 'session_bundle', 36000, 10, 60) is not null, 'second bundle size lives next to the first');
select is(public.set_subject_price(tests.id('phyA'), 'session_bundle', null, 5), null, 'withdraws an option');
select throws_ok($$select public.set_subject_price(tests.id('phyA'), 'session_bundle', 100)$$, 'PT422', null, 'bundle needs a session count');
select throws_ok($$select public.set_subject_price(tests.id('phyA'), 'session_bundle', 100, 5)$$, 'PT422', null, 'bundle needs a validity');
select throws_ok($$select public.set_subject_price(tests.id('phyA'), 'monthly', 100, 5)$$, 'PT422', null, 'monthly takes no session count');
select throws_ok($$select public.set_subject_price(tests.id('phyA'), 'monthly', -1)$$, 'PT422', null, 'negative price refused');

-- ================================================================= packages
select ok(tests.remember('pkgA', public.save_package('Science', 90000, 30, jsonb_build_array(
  jsonb_build_object('subject_id', tests.id('phyA'), 'share_bp', 6000),
  jsonb_build_object('subject_id', tests.id('chemA'), 'share_bp', 4000)))) is not null, 'creates a package');
select throws_ok($$select public.save_package('Bad', 100, 30, jsonb_build_array(jsonb_build_object('subject_id', tests.id('phyA'), 'share_bp', 9999)))$$,
  'PT422', null, 'split must total 100%');
select throws_ok($$select public.save_package('Bad', 100, 30, jsonb_build_array(
  jsonb_build_object('subject_id', tests.id('phyA'), 'share_bp', 5000), jsonb_build_object('subject_id', tests.id('phyA'), 'share_bp', 5000)))$$,
  'PT422', null, 'duplicate subject refused');
select throws_ok($$select public.save_package('Bad', 100, 30, '[{"subject_id":"nope","share_bp":10000}]')$$, 'PT422', null, 'malformed items refused');
select throws_ok($$select public.save_package('Bad', 100, 30, '{}')$$, 'PT422', null, 'non-array items refused');
select throws_ok($$select public.save_package('Bad', 100, 30, jsonb_build_array(jsonb_build_object('subject_id', tests.id('phyB'), 'share_bp', 10000)))$$,
  'PT404', null, 'subject of another center refused');
select lives_ok($$select public.save_package('Science 2', 90000, 30, jsonb_build_array(
  jsonb_build_object('subject_id', tests.id('chemA'), 'share_bp', 4000), jsonb_build_object('subject_id', tests.id('phyA'), 'share_bp', 6000)), tests.id('pkgA'))$$, 'renames');
select is((select count(*)::int from public.package_versions where package_id = tests.id('pkgA')), 1, 'rename opens no new version');
select lives_ok($$select public.save_package('Science 2', 100000, 30, jsonb_build_array(
  jsonb_build_object('subject_id', tests.id('phyA'), 'share_bp', 5000), jsonb_build_object('subject_id', tests.id('chemA'), 'share_bp', 5000)), tests.id('pkgA'))$$, 'reprices');
select results_eq($$select price_piasters, valid_to is null from public.package_versions where package_id = tests.id('pkgA') order by price_piasters$$,
  $$values (90000::bigint, false), (100000::bigint, true)$$, 'old version kept and closed, new one current');
select throws_ok($$select public.archive_subject(tests.id('phyA'))$$, 'PT409', null, 'subject in an active package cannot be archived');
select tests.as_user('ownerB');
select throws_ok($$select public.archive_package(tests.id('pkgA'))$$, 'PT404', null, 'ownerB: cannot archive center A package');

-- Immutability holds even for the table owner.
select tests.as_postgres();
select throws_ok($$update public.subject_prices set amount_piasters = 1$$, 'PT403', null, 'price history cannot be edited');
select throws_ok($$update public.subject_prices set valid_to = null where valid_to is not null$$, 'PT403', null, 'a closed price cannot be reopened');
select throws_ok($$delete from public.package_versions$$, 'PT403', null, 'package versions cannot be deleted');
select throws_ok($$update public.package_subjects set share_bp = 1$$, 'PT403', null, 'package split cannot be edited');
select throws_ok($$update public.audit_log set action = 'x.y'$$, 'PT403', null, 'audit log cannot be edited');
select throws_ok($$delete from public.audit_log$$, 'PT403', null, 'audit log cannot be deleted');
select throws_ok($$insert into public.package_subjects (package_version_id, subject_id, center_id, share_bp)
  select v.id, s.id, v.center_id, 100 from public.package_versions v, public.subjects s
  where v.valid_to is null and s.id = tests.id('phyB')$$, '23503', null, 'foreign key blocks a cross-center package item');

-- ============================================================== invitations
select tests.as_user('staffA3');
select throws_ok($$select * from public.invite_teacher(tests.code('teacherT2'), 5000)$$, 'PT403', null, 'staff cannot propose a share');
select is((select outcome from public.invite_teacher('ZZZZZZZZZ0')), 'not_found', 'unknown Teacher ID');
select is((select outcome from public.invite_teacher(tests.code('teacherT'))), 'already_member', 'already a member');
select tests.as_user('staffA1');
select throws_ok($$select * from public.invite_teacher(tests.code('teacherT2'))$$, 'PT403', null, 'staff without teachers.invite: refused');
select tests.as_user('ownerA');
select ok(tests.remember('inv1', (select invitation_id from public.invite_teacher(lower(tests.code('teacherT2')), 4000))) is not null, 'ownerA: invites with a share');
select is((select outcome from public.invite_teacher(tests.code('teacherT2'))), 'already_invited', 'one pending invitation per teacher');
select is((select teacher_share_bp from public.teacher_invitation_terms), 4000, 'ownerA: sees the terms');
select tests.as_user('staffA3');
select is((select count(*)::int from public.teacher_invitations), 1, 'staff with teachers.invite: sees invitations');
select is_empty('select * from public.teacher_invitation_terms', 'staff: never sees the proposed share');
select tests.as_user('ownerB');
select is_empty('select * from public.teacher_invitations', 'ownerB: sees no center A invitation');
select is_empty('select * from public.teacher_invitation_terms', 'ownerB: sees no center A terms');
select throws_ok($$select public.cancel_teacher_invitation(tests.id('inv1'))$$, 'PT404', null, 'ownerB: cannot cancel it');
select tests.as_user('teacherT');
select is_empty('select * from public.teacher_invitations', 'another teacher: does not see it');
select throws_ok($$select public.respond_teacher_invitation(tests.id('inv1'), true)$$, 'PT404', null, 'another teacher: cannot accept it');
select tests.as_user('ownerA');
select throws_ok($$select public.respond_teacher_invitation(tests.id('inv1'), true)$$, 'PT403', null, 'the center cannot accept for him');
select tests.as_user('teacherT2');
select results_eq('select i.center_name, t.teacher_share_bp from public.teacher_invitations i join public.teacher_invitation_terms t on t.invitation_id = i.id',
  $$values ('Center A', 4000)$$, 'invited teacher: sees center name and terms');
select is_empty('select id from public.centers', 'invited teacher: no center access before accepting');
select lives_ok($$select public.respond_teacher_invitation(tests.id('inv1'), true)$$, 'accepts');
select throws_ok($$select public.respond_teacher_invitation(tests.id('inv1'), true)$$, 'PT409', null, 'double accept refused');
select set_eq('select id from public.centers', array[tests.id('A')], 'member of center A after accepting');
select results_eq('select version, teacher_share_bp from public.teacher_agreements', $$values (1, 4000)$$, 'agreement version 1 created');

-- reject, cancel, expire
select tests.as_user('ownerB');
select ok(tests.remember('inv2', (select invitation_id from public.invite_teacher(tests.code('teacherT2')))) is not null, 'ownerB: invites without terms');
select tests.as_user('teacherT2');
select lives_ok($$select public.respond_teacher_invitation(tests.id('inv2'), false)$$, 'rejects');
select set_eq('select id from public.centers', array[tests.id('A')], 'rejecting gives no membership');
select tests.as_user('ownerB');
select ok(tests.remember('inv3', (select invitation_id from public.invite_teacher(tests.code('teacherT2')))) is not null, 'can invite again after a rejection');
select lives_ok($$select public.cancel_teacher_invitation(tests.id('inv3'))$$, 'cancels');
select tests.as_user('teacherT2');
select throws_ok($$select public.respond_teacher_invitation(tests.id('inv3'), true)$$, 'PT409', null, 'cancelled invitation cannot be accepted');
select tests.as_user('ownerB');
select ok(tests.remember('inv4', (select invitation_id from public.invite_teacher(tests.code('teacherT2')))) is not null, 'invites again');
select tests.as_postgres();
update public.teacher_invitations set expires_at = now() - interval '1 minute' where id = tests.id('inv4');
select tests.as_user('teacherT2');
select throws_ok($$select public.respond_teacher_invitation(tests.id('inv4'), true)$$, 'PT409', null, 'expired invitation cannot be accepted');
select tests.as_user('ownerB');
select is((select outcome from public.invite_teacher(tests.code('teacherT2'))), 'invited', 'an expired invitation does not block a new one');

-- Guessing Teacher IDs is rate limited, and the counter survives misses.
select tests.as_user('ownerB');
select is((select count(*)::int from generate_series(1, 40) g, lateral public.invite_teacher('ZZZZZZZZZ' || (g % 10)) o where o.outcome = 'not_found') <= 20,
  true, 'at most 20 Teacher ID attempts per hour');
select is((select outcome from public.invite_teacher(tests.code('teacherT2'))), 'rate_limited', 'then even a valid ID is refused');

-- =============================================================== agreements
select tests.as_user('ownerA');
select lives_ok($$select public.set_teacher_agreement(tests.id('teacherT'), 5000)$$, 'ownerA: sets the general share');
select lives_ok($$select public.set_teacher_agreement(tests.id('teacherT'), 7000, tests.id('phyA'))$$, 'ownerA: overrides one subject');
select lives_ok($$select public.set_teacher_agreement(tests.id('teacherT'), 6000, null, current_date + 40)$$, 'ownerA: schedules a change');
select throws_ok($$select public.set_teacher_agreement(tests.id('teacherT'), 5000, null, current_date - 5)$$, 'PT422', null, 'back-dating refused');
select throws_ok($$select public.set_teacher_agreement(tests.id('teacherT'), 10001)$$, 'PT422', null, 'share above 100% refused');
select throws_ok($$select public.set_teacher_agreement(tests.id('teacherT'), null)$$, 'PT422', null, 'general share cannot be empty');
select throws_ok($$select public.set_teacher_agreement(tests.id('teacherT'), 5000, tests.id('chemA'))$$, 'PT422', null, 'override only for a subject he teaches');
select tests.as_user('staffA3');
select throws_ok($$select public.set_teacher_agreement(tests.id('teacherT'), 1)$$, 'PT403', null, 'staff: cannot set shares');
select is_empty('select * from public.teacher_agreements', 'staff: cannot read agreements');
select tests.as_user('ownerB');
select is_empty('select * from public.teacher_agreements', 'ownerB: cannot read center A agreements of a shared teacher');
select tests.as_user('teacherT');
select is((select count(*)::int from public.teacher_agreements), 3, 'teacherT: reads his own terms');
select tests.as_postgres();
select is((select teacher_share_bp from private.applicable_agreement(tests.id('A'), tests.id('teacherT'), tests.id('phyA'), current_date + 1)), 7000, 'override wins for its subject');
select is((select teacher_share_bp from private.applicable_agreement(tests.id('A'), tests.id('teacherT'), tests.id('chemA'), current_date + 1)), 5000, 'general share for others');
select is((select teacher_share_bp from private.applicable_agreement(tests.id('A'), tests.id('teacherT'), tests.id('chemA'), current_date + 41)), 6000, 'scheduled change applies from its date');
select is_empty($$select * from private.applicable_agreement(tests.id('B'), tests.id('teacherT'), tests.id('phyB'), current_date + 1)$$, 'no agreement in center B');
select throws_ok('update public.teacher_agreements set teacher_share_bp = 1', 'PT403', null, 'agreements cannot be edited');
select tests.as_user('ownerA');
select lives_ok($$select public.set_teacher_agreement(tests.id('teacherT'), null, tests.id('phyA'))$$, 'removes the override');
select tests.as_postgres();
select is((select teacher_share_bp from private.applicable_agreement(tests.id('A'), tests.id('teacherT'), tests.id('phyA'), current_date + 1)), 5000, 'back to the general share');

-- ======================================================= enrollments, teacher visibility
select tests.as_user('staffA2');
select ok(tests.remember('enr1', public.enroll_student(tests.id('SA'), tests.id('phyA'))) is not null, 'staff with students.write: enrolls');
select is(public.enroll_student(tests.id('SA'), tests.id('phyA')), tests.id('enr1'), 'enrolling twice is idempotent');
select throws_ok($$select public.enroll_student(tests.id('SB'), tests.id('phyA'))$$, 'PT404', null, 'student of another center refused');
select throws_ok($$select public.enroll_student(tests.id('SA'), tests.id('phyB'))$$, 'PT404', null, 'subject of another center refused');
select tests.as_user('staffA1');
select throws_ok($$select public.enroll_student(tests.id('SA'), tests.id('chemA'))$$, 'PT403', null, 'staff without students.write: refused');
select is((select count(*)::int from public.enrollments), 1, 'staff with students.read: reads enrollments');
select tests.as_user('teacherT');
select results_eq($$select student_id, student_number, full_name from public.my_teaching_students(tests.id('A'))$$,
  $$values (tests.id('SA'), 1001::bigint, 'Student SA')$$, 'teacherT: sees his enrolled student');
select is_empty($$select * from public.my_teaching_students(tests.id('B'))$$, 'teacherT: nobody enrolled in center B');
select is_empty($$select * from public.my_teaching_students(tests.id('A'), null, 1001)$$, 'keyset cursor moves past the last number');
select is_empty('select id from public.students', 'teacherT: still no direct access to student rows (phone)');
select is_empty('select id from public.guardian_contacts', 'teacherT: no guardian data');
select set_eq('select id from public.subjects', array[tests.id('phyA'), tests.id('phyB')], 'teacherT: reads his own subjects only');
select is_empty('select id from public.packages', 'teacherT: no package splits');
select tests.as_user('teacherT2');
select is_empty($$select * from public.my_teaching_students(tests.id('A'))$$, 'teacherT2 (same center, other subjects): sees no student');
select is_empty('select id from public.enrollments', 'teacherT2: sees no enrollment');
select tests.as_user('studentSA');
select set_eq('select id from public.subjects', array[tests.id('phyA')], 'studentSA: reads his enrolled subject only');
select set_eq('select id from public.enrollments', array[tests.id('enr1')], 'studentSA: reads his enrollment');
select is_empty('select id from public.packages', 'studentSA: no packages');
select is_empty('select id from public.teacher_agreements', 'studentSA: no agreements');
select is_empty('select id from public.guardian_contacts', 'studentSA: no guardian contacts');
select tests.as_user('studentSB');
select is_empty('select id from public.subjects', 'studentSB: nothing from center A');

-- ================================================================ guardians
select tests.as_user('staffA2');
select ok(tests.remember('g1', public.save_guardian_contact(tests.id('SA'), 'Guardian One', '01000000011', 'father', true)) is not null, 'adds a guardian');
select ok(tests.remember('g2', public.save_guardian_contact(tests.id('SA'), 'Guardian Two', '01000000012', 'mother', true)) is not null, 'adds another as primary');
select set_eq('select id from public.guardian_contacts where is_primary', array[tests.id('g2')], 'one primary guardian');
select throws_ok($$select public.save_guardian_contact(tests.id('SA'), 'Bad', '12')$$, 'PT422', null, 'bad phone refused');
select throws_ok($$select public.save_guardian_contact(tests.id('SB'), 'Guardian X', '01000000013')$$, 'PT404', null, 'student of another center refused');
select lives_ok($$select public.record_guardian_consent(tests.id('g1'), 'whatsapp', true, 'paper')$$, 'records consent');
select tests.as_postgres();
select ok(private.has_guardian_consent(tests.id('g1'), 'whatsapp'), 'consent is active');
select ok(not private.has_guardian_consent(tests.id('g1'), 'ai_call'), 'consent is per channel');
select ok(not private.has_guardian_consent(tests.id('g2'), 'whatsapp'), 'no record means no consent');
select throws_ok('delete from public.guardian_consents', 'PT403', null, 'consent history cannot be deleted');
select tests.as_user('staffA2');
select lives_ok($$select public.save_guardian_contact(tests.id('SA'), 'Guardian One', '01000000099', 'father', false, tests.id('g1'))$$, 'changes the phone');
select tests.as_postgres();
select ok(not private.has_guardian_consent(tests.id('g1'), 'whatsapp'), 'a new number needs a new consent');
select tests.as_user('staffA2');
select lives_ok($$select public.record_guardian_consent(tests.id('g1'), 'whatsapp', true, 'verbal')$$, 'consents again');
select lives_ok($$select public.record_guardian_consent(tests.id('g1'), 'whatsapp', false, 'message_reply')$$, 'opts out');
select tests.as_postgres();
select ok(not private.has_guardian_consent(tests.id('g1'), 'whatsapp'), 'opt-out is immediate');
select ok(not exists (select 1 from public.audit_log where summary::text like '%0100000%' or summary::text like '%Guardian%'), 'no guardian name or phone in the audit log');
select tests.as_user('staffA3');
select throws_ok($$select public.save_guardian_contact(tests.id('SA'), 'Guardian X', '01000000013')$$, 'PT403', null, 'staff without permission: cannot write guardians');
select is_empty('select id from public.guardian_contacts', 'staff without permission: cannot read guardians');
select tests.as_user('staffB1');
select is_empty('select id from public.guardian_contacts', 'center B staff: no center A guardians');
select is_empty('select id from public.guardian_consents', 'center B staff: no center A consents');
select throws_ok($$select public.record_guardian_consent(tests.id('g1'), 'whatsapp', true, 'paper')$$, 'PT404', null, 'center B staff: cannot consent for center A');
select throws_ok($$select public.remove_guardian_contact(tests.id('g1'))$$, 'PT404', null, 'center B staff: cannot remove center A guardian');

-- ==================================================================== admin
select tests.as_user('admin', 'aal2');
select is((select count(*)::int from public.subjects), 3, 'admin: reads the catalog of all centers');
select ok((select count(*) from public.teacher_agreements) > 0, 'admin: reads agreements');
select is_empty('select id from public.enrollments', 'admin: no enrollments (student data)');
select is_empty('select id from public.guardian_contacts', 'admin: no guardians');
select is_empty('select id from public.teacher_invitations', 'admin: no invitations');
select tests.as_user('admin');
select is_empty('select id from public.subjects', 'admin without MFA: nothing');

-- =========================================================== pickers, removal, archive
select tests.as_user('staffA3');
select set_eq('select teacher_user_id from public.center_teachers()', array[tests.id('teacherT'), tests.id('teacherT2')], 'catalog staff: teacher names for the picker');
select tests.as_user('staffA1');
select is_empty('select * from public.center_teachers()', 'other staff: no teacher list');
select throws_ok($$select public.remove_teacher(tests.id('teacherT'))$$, 'PT403', null, 'staff: cannot remove a teacher');
select tests.as_user('ownerA');
select throws_ok($$select public.remove_teacher(tests.id('teacherT'))$$, 'PT409', null, 'teacher with active subjects cannot be removed');
select lives_ok($$select public.archive_package(tests.id('pkgA'))$$, 'archives the package');
select lives_ok($$select public.archive_subject(tests.id('phyA'))$$, 'then the subject can be archived');
select ok((select ended_at is not null from public.enrollments where id = tests.id('enr1')), 'archiving ends enrollments');
select lives_ok($$select public.remove_teacher(tests.id('teacherT'))$$, 'then the teacher can be removed');
select tests.as_user('teacherT');
select set_eq('select id from public.centers', array[tests.id('B')], 'removed teacher: loses center A, keeps center B');
select is((select count(*)::int from public.teacher_agreements), 4, 'removed teacher: still reads his past terms');

-- =============================================== generic: no direct writes for anyone
select tests.as_postgres();
create temp table new_tables as select unnest(array['subjects', 'subject_prices', 'packages', 'package_versions', 'package_subjects',
  'teacher_invitations', 'teacher_invitation_terms', 'teacher_agreements', 'enrollments', 'guardian_contacts', 'guardian_consents']) as t;
select ok(not has_table_privilege('authenticated', 'public.' || t, 'INSERT,UPDATE,DELETE,TRUNCATE')
      and not has_any_column_privilege('authenticated', 'public.' || t, 'INSERT,UPDATE'), 'no direct writes: ' || t) from new_tables;
select ok(not has_table_privilege('anon', 'public.' || t, 'SELECT'), 'anon cannot read: ' || t) from new_tables;

-- Suspending a center closes everything at once.
select tests.as_user('admin', 'aal2');
select lives_ok($$select public.admin_set_center_status(tests.id('A'), 'suspended')$$, 'admin suspends center A');
select tests.as_user('ownerA');
select is_empty('select id from public.subjects', 'suspended: owner sees no catalog');
select throws_ok($$select public.save_subject('Biology')$$, 'PT403', null, 'suspended: owner cannot write');

select * from finish();
rollback;
