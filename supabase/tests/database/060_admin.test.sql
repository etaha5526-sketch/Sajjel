-- Admin module (step 7): only the platform admin with TOTP; reads are audited.
begin;
select * from no_plan();
select tests.seed_world();
create function tests.err(p_who text, p_aal text, p_sql text) returns text language plpgsql as $$
begin
  if p_who = 'anon' then perform tests.as_anon(); else perform tests.as_user(p_who, p_aal); end if;
  execute p_sql;
  perform tests.as_postgres();
  return 'ok';
exception when others then perform tests.as_postgres(); return sqlstate; end $$;

create temp table calls (sql text);
insert into calls values
  ($$select public.admin_dashboard()$$),
  ($$select * from public.admin_problems()$$),
  ($$select public.admin_deletion_requests()$$),
  ($$select public.admin_finish_deletion(tests.id('teacherT2'))$$),
  ($$select public.admin_whatsapp()$$),
  ($$select public.admin_set_feature('whatsapp', false)$$),
  ($$select public.admin_set_template(gen_random_uuid(), false)$$),
  ($$select * from public.admin_centers()$$),
  ($$select public.admin_billing()$$),
  ($$select * from public.admin_usage()$$),
  ($$select * from public.admin_invoices()$$),
  ($$select public.admin_invoice(gen_random_uuid())$$),
  ($$select public.admin_pay_invoice(gen_random_uuid(), 1, 'cash', gen_random_uuid())$$),
  ($$select public.admin_undo_invoice_payment(gen_random_uuid(), 'x y z')$$),
  ($$select public.admin_set_billing_terms(5, 10, 14)$$),
  ($$select public.admin_extend_invoice(gen_random_uuid(), '2027-01-01', 'x y z')$$),
  ($$select public.admin_center(tests.id('A'))$$),
  ($$select public.admin_rename_center(tests.id('A'), 'Center A')$$),
  ($$select public.admin_set_center_status(tests.id('A'), 'active')$$),
  ($$select * from public.admin_students(tests.id('A'))$$),
  ($$select public.admin_student((select id from public.students limit 1))$$),
  ($$select * from public.admin_teachers()$$),
  ($$select public.admin_plans()$$),
  ($$select public.admin_save_plan('Hack', '[{"above":0,"unit_piasters":0}]')$$),
  ($$select public.admin_archive_plan(gen_random_uuid())$$),
  ($$select public.admin_set_center_plan(tests.id('A'), gen_random_uuid(), 0)$$),
  ($$select * from public.admin_audit()$$),
  ($$select public.admin_set_account_disabled(tests.id('teacherT2'), false)$$);
select is(tests.err(w, 'aal2', sql), 'PT403', w || ' refused: ' || sql)
from calls, unnest(array['ownerA', 'staffA2', 'teacherT', 'studentSA']) w;
select is(tests.err('admin', 'aal1', sql), 'PT403', 'admin without TOTP refused: ' || sql) from calls;
select is(tests.err('anon', '', sql), '42501', 'anon refused: ' || sql) from calls;
select is(count(*)::int, 28, 'every admin_ function is in this matrix')
from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname like 'admin\_%';

-- Centers
select tests.as_user('admin', 'aal2');
select results_eq($$select code, students_count from public.admin_centers()$$,
  $$values ('centera', 1::bigint), ('centerb', 1::bigint)$$, 'both centers with their student counts');
select is((select string_agg(code, ',') from public.admin_centers('centerb')), 'centerb', 'search by code');
select is((select string_agg(code, ',') from public.admin_centers('center a')), 'centera', 'search by name');
select is_empty($$select * from public.admin_centers('%')$$, 'a percent sign is text, not a wildcard');
select is((select string_agg(code, ',') from public.admin_centers(null, null, 'Center A', tests.id('A'))), 'centerb', 'next page');
select is(public.admin_center(tests.id('A')) ->> 'students', '1', 'center details');
select is(jsonb_array_length(public.admin_center(tests.id('A')) -> 'members'), 5, 'owner, 3 staff, 1 teacher');
select throws_ok($$select public.admin_center(gen_random_uuid())$$, 'PT404', null, 'unknown center');
select lives_ok($$select public.admin_rename_center(tests.id('A'), ' New Name ')$$, 'rename');
select is((select name from public.centers where id = tests.id('A')), 'New Name', 'renamed and trimmed');
select throws_ok($$select public.admin_rename_center(tests.id('A'), ' ')$$, 'PT422', null, 'empty name');

-- Suspension ends sessions of that center only; teachers keep theirs.
select tests.as_postgres();
insert into auth.sessions (id, user_id, created_at, updated_at)
select gen_random_uuid(), tests.id(k), now(), now()
from unnest(array['ownerA', 'staffA1', 'studentSA', 'teacherT', 'ownerB', 'studentSB']) k;
select tests.as_user('admin', 'aal2');
select lives_ok($$select public.admin_set_center_status(tests.id('A'), 'suspended')$$, 'suspend');
select tests.as_postgres();
select bag_eq($$select user_id from auth.sessions$$,
  $$select tests.id(k) from unnest(array['teacherT', 'ownerB', 'studentSB']) k$$, 'only that center is signed out');
select tests.as_user('ownerA');
select is_empty($$select id from public.students$$, 'a suspended owner reads nothing');
select tests.as_user('studentSA');
select is_empty($$select id from public.students$$, 'a suspended student reads nothing');
select tests.as_user('admin', 'aal2');
select lives_ok($$select public.admin_set_center_status(tests.id('A'), 'active')$$, 'reactivate');
select tests.as_user('ownerA');
select isnt_empty($$select id from public.students$$, 'everything is back');

-- Students: full read for the admin, each look audited; tables stay closed.
select tests.as_user('admin', 'aal2');
select is_empty($$select id from public.students$$, 'no direct table access');
select is((select full_name from public.admin_students(tests.id('A'))),
  (select full_name from public.admin_students(tests.id('A'), '')), 'list');
select is((select count(*)::int from public.admin_students(tests.id('A'), 'no such student')), 0, 'search without a match');
create temp table s as select id, student_number from public.admin_students(tests.id('A'));
select is((select count(*)::int from public.admin_students(tests.id('A'), (select student_number::text from s))), 1, 'search by number');
select is(public.admin_student((select id from s)) ->> 'center_id', tests.id('A')::text, 'details');
select ok(public.admin_student((select id from s)) ?& array['guardians', 'subjects', 'due_piasters', 'payments', 'attendance', 'exams'], 'all sections');
select throws_ok($$select public.admin_student(gen_random_uuid())$$, 'PT404', null, 'unknown student');
select tests.as_user('ownerA');
select ok((select count(*) from public.audit_log where action = 'admin.student_view') = 2, 'the owner sees each look in his log');
select tests.as_user('ownerB');
select is((select count(*)::int from public.audit_log where action like 'admin.%'), 0, 'another owner does not');

-- Teachers
select tests.as_user('admin', 'aal2');
select is((select centers from public.admin_teachers() where user_id = tests.id('teacherT')), array['Center B', 'New Name'], 'centers of a teacher');
select is((select count(*)::int from public.admin_teachers('teacher.t2')), 1, 'search by username');

-- Plans: a change counts from next month.
create temp table p as select public.admin_save_plan('Basic', '[{"above":0,"unit_piasters":1000},{"above":1000,"unit_piasters":800}]', 50, 300) as id;
select is(public.admin_plans() -> 0 -> 'tiers' -> 1 ->> 'unit_piasters', '800', 'tiers saved');
select throws_ok($$select public.admin_save_plan('basic x', '[{"above":5,"unit_piasters":1}]')$$, 'PT422', null, 'tiers must start at 0');
select throws_ok($$select public.admin_save_plan('basic x', '[{"above":0,"unit_piasters":1},{"above":0,"unit_piasters":2}]')$$, 'PT422', null, 'repeated tier');
select throws_ok($$select public.admin_save_plan('basic x', '[{"above":0}]')$$, 'PT422', null, 'tier without a price');
select throws_ok($$select public.admin_save_plan('basic x', '[{"above":0,"unit_piasters":-1}]')$$, 'PT422', null, 'negative price');
select throws_ok($$select public.admin_save_plan('basic x', '{}')$$, 'PT422', null, 'not a list');
select throws_ok($$select public.admin_save_plan('Basic', '[{"above":0,"unit_piasters":1}]')$$, 'PT409', null, 'name taken');
select lives_ok($$select public.admin_set_center_plan(tests.id('A'), (select id from p), 500)$$, 'plan for a center');
select throws_ok($$select public.admin_set_center_plan(tests.id('A'), (select id from p), 10001)$$, 'PT422', null, 'discount above 100%');
select throws_ok($$select public.admin_archive_plan((select id from p))$$, 'PT409', null, 'a plan in use stays');
select is(public.admin_center(tests.id('A')) -> 'plan' ->> 'discount_bp', '500', 'center shows its plan');
select tests.as_postgres();
insert into public.platform_plans (id, name) values ('00000000-0000-0000-0000-0000000000aa', 'Dated');
insert into public.platform_plan_versions (id, plan_id, valid_from, valid_to) values
  ('00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000aa', '2026-03-10 10:00Z', '2026-05-15 10:00Z'),
  ('00000000-0000-0000-0000-0000000000a2', '00000000-0000-0000-0000-0000000000aa', '2026-05-15 10:00Z', null);
select is(right(private.billing_plan_version('00000000-0000-0000-0000-0000000000aa', m)::text, 2), v, 'price of ' || m)
from (values (date '2026-03-01', 'a1'), ('2026-04-01', 'a1'), ('2026-05-01', 'a1'), ('2026-06-01', 'a2')) x (m, v);
insert into public.center_plans (center_id, plan_id, discount_bp, created_at) values
  (tests.id('B'), '00000000-0000-0000-0000-0000000000aa', 0, '2026-03-10 10:00Z'),
  (tests.id('B'), '00000000-0000-0000-0000-0000000000aa', 1000, '2026-05-15 10:00Z');
select is((select discount_bp from private.billing_center_plan(tests.id('B'), m)), v, 'discount of ' || m)
from (values (date '2026-03-01', 0), ('2026-05-01', 0), ('2026-06-01', 1000)) x (m, v);

-- Dashboard and audit
select tests.as_user('admin', 'aal2');
select is(public.admin_dashboard() ->> 'students', '2', 'dashboard counts students');
select is(public.admin_dashboard() ->> 'active_centers', '2', 'dashboard counts centers');
select lives_ok($$select public.admin_set_account_disabled(tests.id('teacherT2'), true)$$, 'disable a teacher');
select is((select string_agg(distinct action, ',') from public.admin_audit(null, true)), 'account.disable', 'security events only');
select is((select count(*)::int from public.admin_audit(tests.id('B')) where center_name <> 'Center B'), 0, 'filter by center');
select is((select count(*)::int from public.admin_audit(null, false, null, null, 3)), 3, 'page size');
select is(
  (select array_agg(id) from (
     select id from public.admin_audit(null, false, null, null, 3) union all
     select b.id from (select created_at, id from public.admin_audit(null, false, null, null, 3) order by created_at, id limit 1) l,
       lateral public.admin_audit(null, false, l.created_at, l.id, 3) b) x),
  (select array_agg(id) from public.admin_audit(null, false, null, null, 6)), 'pages join without gaps');

select * from finish();
rollback;
