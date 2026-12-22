-- Subscriptions and payments on screen (step 12): door sessions covered by a
-- later subscription, one payment for several debts, account, receipts, dues,
-- renewals, and who may see what.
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
-- An attended session [p_ago] days ago, let in without paying.
create function tests.door(p_student text, p_subject text, p_ago integer) returns void language plpgsql security definer as $$
declare v_sub uuid; v_session uuid; v_day date := tests.today() - p_ago; v_at timestamptz := (v_day + time '12:00') at time zone 'Africa/Cairo';
begin
  v_at := v_at + make_interval(mins => (select count(*)::int from public.class_sessions));
  insert into public.class_sessions (center_id, subject_id, business_date, starts_at, ends_at, status)
  values (tests.id('A'), tests.id(p_subject), v_day, v_at, v_at + interval '1 hour', 'closed')
  returning id into v_session;
  insert into public.subscriptions (center_id, student_id, kind, subject_id, subject_price_id, list_price_piasters, starts_on, ends_on,
                                    sessions_total, sessions_used, request_id)
  values (tests.id('A'), tests.id(p_student), 'per_session', tests.id(p_subject),
          (select id from public.subject_prices where subject_id = tests.id(p_subject) and model = 'per_session' and valid_to is null),
          5000, v_day, v_day, 1, 1, gen_random_uuid()) returning id into v_sub;
  insert into public.attendance (center_id, session_id, business_date, subject_id, student_id, status, method, coverage, subscription_id, recorded_at)
  values (tests.id('A'), v_session, v_day, tests.id(p_subject), tests.id(p_student), 'present', 'manual', 'per_session', v_sub, now());
end $$;
create function tests.due(p_student text) returns bigint language sql security definer as $$
  select coalesce(sum(price_piasters - paid_piasters), 0)::bigint from public.subscriptions where student_id = tests.id(p_student) and cancelled_at is null $$;
create function tests.covered(p_student text) returns text language sql security definer as $$
  select string_agg(coverage || ':' || n, ',' order by coverage) from (
    select coverage::text, count(*) n from public.attendance where student_id = tests.id(p_student) group by 1) x $$;
grant execute on all functions in schema tests to public;

insert into public.staff_permissions (center_id, user_id, permission) values
  (tests.id('A'), tests.id('staffA1'), 'payments.collect'),
  (tests.id('A'), tests.id('staffA2'), 'receipts.print');

select tests.as_user('ownerA');
select tests.keep('phys', public.save_subject('Physics', 'G3', tests.id('teacherT')));
select tests.keep('chem', public.save_subject('Chemistry', 'G3', null));
select tests.keep('pMonth', public.set_subject_price(tests.id('phys'), 'monthly', 30000));
select tests.keep('pBundle', public.set_subject_price(tests.id('phys'), 'session_bundle', 20000, 3, 30));
select tests.keep('pOne', public.set_subject_price(tests.id('phys'), 'per_session', 5000));
select tests.keep('pChem', public.set_subject_price(tests.id('chem'), 'per_session', 5000));
select tests.keep('pkg', public.save_package('Both', 40000, 30, jsonb_build_array(
  jsonb_build_object('subject_id', tests.id('phys'), 'share_bp', 5000), jsonb_build_object('subject_id', tests.id('chem'), 'share_bp', 5000))));
select public.set_teacher_agreement(tests.id('teacherT'), 6000);
select tests.keep('S' || n, (select student_id from public.register_student('Student ' || n, p_student_number => 2000 + n,
  p_enrollments => jsonb_build_array(jsonb_build_object('subject_id', tests.id('phys')), jsonb_build_object('subject_id', tests.id('chem'))))))
from generate_series(1, 9) n;
select tests.as_postgres();
select tests.keep('pkgV', (select id from public.package_versions where package_id = tests.id('pkg')));

-- Door sessions covered by what he buys next ------------------------------------
select tests.door('S1', 'phys', n) from unnest(array[10, 6, 4, 2, 0]) n;
select tests.door('S1', 'chem', 4);
select is(tests.due('S1'), 30000::bigint, 'six sessions on credit');
select tests.as_user('staffA1');
select throws_ok($$select * from public.sell_subscription(tests.id('S1'), gen_random_uuid(), tests.id('pBundle'), p_starts_on => tests.today() - 5)$$,
  'PT422', null, 'a past start needs an unpaid session on that day');
select throws_ok($$select * from public.sell_subscription(tests.id('S2'), gen_random_uuid(), tests.id('pBundle'), p_starts_on => tests.today() - 6)$$,
  'PT422', null, '... of the same student');
select tests.keep('r1', gen_random_uuid());
select tests.keep('b1', (select subscription_id from public.sell_subscription(tests.id('S1'), tests.id('r1'), tests.id('pBundle'),
  p_starts_on => tests.today() - 6, p_pay_piasters => 20000)));
select is((select subscription_id from public.sell_subscription(tests.id('S1'), tests.id('r1'), tests.id('pBundle'),
  p_starts_on => tests.today() - 6, p_pay_piasters => 20000)), tests.id('b1'), 'a retry finds the sale although the debt is gone');
select tests.as_postgres();
select results_eq($$select starts_on, ends_on, sessions_used from public.subscriptions where id = tests.id('b1')$$,
  $$select tests.today() - 6, tests.today() + 23, 3$$, 'starts that day, all three sessions used by the oldest debts');
select is(tests.covered('S1'), 'per_session:3,session_bundle:3', 'before the period, over the count, another subject: stay');
select is(tests.due('S1'), 15000::bigint, 'and only their debt stays');
select is((select count(*)::int from public.attendance_changes), 0, 'he was present and still is');
select results_eq($$select summary - 'student' from public.audit_log where action = 'subscription.cover'$$,
  $$values ('{"sessions": 3, "debt_removed": 15000}'::jsonb)$$, 'audited once');

select tests.door('S2', 'phys', 0);
select tests.door('S2', 'chem', 0);
select tests.as_user('staffA1');
select lives_ok($$select * from public.sell_subscription(tests.id('S2'), gen_random_uuid(), p_package_version_id => tests.id('pkgV'))$$, 'package');
select tests.as_postgres();
select is(tests.covered('S2') || ' ' || tests.due('S2'), 'package:2 40000', 'a package covers all its subjects, paid or not');

select tests.door('S3', 'phys', 0);
select tests.as_user('staffA1');
select public.collect_payment(id, 1000, 'cash', gen_random_uuid()) from public.subscriptions where student_id = tests.id('S3');
select lives_ok($$select * from public.sell_subscription(tests.id('S3'), gen_random_uuid(), tests.id('pMonth'))$$, 'month');
select tests.as_postgres();
select is(tests.covered('S3') || ' ' || tests.due('S3'), 'per_session:1 34000', 'a partly paid session stays as it is');

select tests.door('S4', 'phys', 0);
select tests.as_user('staffA1');
select tests.keep('m4', (select subscription_id from public.sell_subscription(tests.id('S4'), gen_random_uuid(), tests.id('pBundle'))));
select tests.as_user('ownerA');
select public.correct_attendance(session_id, student_id, 'excused', 'was not there') from public.attendance where student_id = tests.id('S4');
select tests.as_postgres();
select is((select sessions_used from public.subscriptions where id = tests.id('m4')), 0, 'taking the attendance back returns the session to the bundle');

-- One payment for several debts ---------------------------------------------------
select tests.door('S5', 'phys', n) from unnest(array[9, 5, 1]) n;
select is(tests.err(w, $$select * from public.collect_dues(tests.id('S5'), 100, 'cash', gen_random_uuid())$$), c, 'collect_dues: ' || w)
from (values ('anon', '42501'), ('staffA2', 'PT403'), ('staffA3', 'PT403'), ('teacherT', 'PT403'), ('studentSA', 'PT403'), ('ownerB', 'PT404')) x (w, c);
select tests.as_user('staffA1');
select throws_ok($$select * from public.collect_dues(tests.id('S5'), 15001, 'cash', gen_random_uuid())$$, 'PT422', null, 'more than he owes');
select throws_ok($$select * from public.collect_dues(tests.id('S5'), 0, 'cash', gen_random_uuid())$$, 'PT422', null, 'nothing');
select throws_ok($$select * from public.collect_dues(tests.id('S5'), 100, 'cash', null)$$, 'PT422', null, 'no request id');
select tests.keep('r5', gen_random_uuid());
select is((select array_agg(amount_piasters) from public.collect_dues(tests.id('S5'), 12000, 'wallet', tests.id('r5'))),
  array[5000, 5000, 2000]::bigint[], 'oldest first, one receipt each');
select is((select array_agg(amount_piasters) from public.collect_dues(tests.id('S5'), 12000, 'wallet', tests.id('r5'))),
  array[5000, 5000, 2000]::bigint[], 'a retry returns the same receipts');
select throws_ok($$select * from public.collect_dues(tests.id('S5'), 3000, 'wallet', tests.id('r5'))$$, 'PT409', null, 'not for another amount');
select is(tests.due('S5'), 3000::bigint, 'paid once');
select is((select count(*)::int from public.collect_dues(tests.id('S5'), 3000, 'cash', gen_random_uuid())), 1, 'the rest');
select throws_ok($$select * from public.collect_dues(tests.id('S5'), 1, 'cash', gen_random_uuid())$$, 'PT422', null, 'owes nothing');

-- Account ---------------------------------------------------------------------
select is(tests.err(w, $$select public.student_account(tests.id('S1'))$$), c, 'student_account: ' || w)
from (values ('anon', '42501'), ('ownerA', 'ok'), ('staffA1', 'ok'), ('staffA2', 'PT404'), ('staffA3', 'PT404'), ('ownerB', 'PT404'),
             ('teacherT', 'PT404'), ('studentSA', 'PT404'), ('admin', 'PT404')) x (w, c);
select tests.as_user('staffA1');
select is(jsonb_array_length(public.student_account(tests.id('S1')) -> 'enrolled'), 2, 'his subjects');
select is(public.student_account(tests.id('S1')) - 'subscriptions' - 'enrolled',
  jsonb_build_object('student_id', tests.id('S1'), 'student_number', 2001, 'full_name', 'Student 1', 'grade', null, 'archived', false,
                     'today', tests.today(), 'due_piasters', 15000), 'who and how much');
select is((select jsonb_agg(x ->> 'kind' || '/' || (x ->> 'state')) from jsonb_array_elements(public.student_account(tests.id('S1')) -> 'subscriptions') x),
  '["per_session/used_up", "per_session/used_up", "per_session/used_up", "session_bundle/used_up"]', 'what he owes first; covered sessions are not shown');
select is((select x - '{id,subject_ids,package_id,starts_on,ends_on}'::text[] from jsonb_array_elements(public.student_account(tests.id('S2')) -> 'subscriptions') x),
  '{"kind": "package", "state": "live", "title": "Both", "subjects": "Chemistry، Physics", "price_piasters": 40000, "paid_piasters": 0,
    "sessions_used": 0, "ending": false}', 'a package');

select tests.as_user('ownerA');
select tests.keep('sa', (select subscription_id from public.sell_subscription(tests.id('SA'), gen_random_uuid(), tests.id('pBundle'),
  p_discount_piasters => 5000, p_discount_reason => 'his brother is here', p_pay_piasters => 10000)));
select ok(public.student_account(tests.id('SA')) #>> '{subscriptions,0,reason}' = 'his brother is here', 'staff see the reason of a discount');
select tests.as_user('studentSA');
select is(public.student_account() ->> 'due_piasters', '5000', 'the student sees what he owes');
select is(public.student_account() #> '{subscriptions,0,reason}', null, '... not the staff note');
select is(tests.err(w, 'select public.student_account()'), 'PT404', 'own account: only students, ' || w) from unnest(array['ownerA', 'teacherT', 'admin']) w;

-- Receipts ---------------------------------------------------------------------
select is(tests.err(w, 'select * from public.receipts()'), c, 'receipts: ' || w)
from (values ('anon', '42501'), ('ownerA', 'ok'), ('staffA1', 'ok'), ('staffA2', 'ok'), ('staffA3', 'PT403'), ('ownerB', 'ok'),
             ('teacherT', 'PT403'), ('studentSA', 'ok'), ('admin', 'PT403')) x (w, c);
select tests.as_user('ownerB');
select is((select count(*)::int from public.receipts()), 0, 'another center: none');
select tests.as_user('studentSA');
select is((select array_agg(full_name) from public.receipts()), array['Student SA'], 'a student: his own');
select tests.as_user('staffA2');
select is((select array_agg(receipt_seq) from public.receipts()), array[7, 6, 5, 4, 3, 2, 1]::bigint[], 'newest first');
select is((select array_agg(receipt_seq) from public.receipts(p_before_year => extract(year from tests.today())::int, p_before_seq => 4, p_limit => 2)),
  array[3, 2]::bigint[], 'next page');
select is((select array_agg(receipt_seq) from public.receipts(tests.id('S5'))), array[6, 5, 4, 3]::bigint[], 'of one student');
select is((select count(*)::int from public.receipts(p_date => tests.today())), 7, 'of a day');
select is((select count(*)::int from public.receipts(p_date => tests.today() - 1)), 0, 'of another day');
select is((select title from public.receipts(p_number => '3')), 'Physics · G3', 'by number');
select is((select count(*)::int from public.receipts(p_number => extract(year from tests.today())::int || '-3')), 1, 'by year and number');
select is((select count(*)::int from public.receipts(p_number => '1999-3')), 0, 'of another year');
select is((select count(*)::int from public.receipts(p_number => 'x')), 0, 'not a number');

select tests.as_postgres();
select tests.keep('p' || receipt_seq, id) from public.payments;
select is(tests.err(w, $$select public.receipt_details(array[tests.id('p7')])$$), c, 'receipt_details: ' || w)
from (values ('anon', '42501'), ('ownerA', 'ok'), ('staffA2', 'ok'), ('staffA3', 'PT403'), ('ownerB', 'ok'), ('teacherT', 'PT403'), ('studentSA', 'ok')) x (w, c);
select tests.as_user('ownerB');
select is(public.receipt_details(array[tests.id('p7')]), '[]', 'another center: nothing');
select tests.as_user('studentSA');
select is(jsonb_array_length(public.receipt_details(array[tests.id('p6'), tests.id('p7')])), 1, 'a student: only his own');
select is(public.receipt_details(array[tests.id('p7')]) #> '{0,collector}', null, '... without the name of the staff member');
select tests.as_user('ownerA');
select is((public.receipt_details(array[tests.id('p7')]) -> 0) - '{id,created_at,starts_on,ends_on,receipt_number,student_id}'::text[],
  '{"kind": "payment", "amount_piasters": 10000, "method": "cash", "center": "Center A", "student_number": 1001, "full_name": "Student SA",
    "title": "Physics · G3", "subscription_kind": "session_bundle", "sessions_total": 3, "price_piasters": 15000, "left_piasters": 5000,
    "collector": "Owner A"}', 'all that is printed');

select public.collect_dues(tests.id('SA'), 5000, 'cash', gen_random_uuid());
select is(public.receipt_details(array[tests.id('p7')]) #>> '{0,left_piasters}', '5000', 'an old receipt keeps what was left then');
select tests.keep('v7', (select payment_id from public.void_payment(tests.id('p7'), 'wrong student', gen_random_uuid())));
select is(public.receipt_details(array[tests.id('p7')]) #>> '{0,voided}', 'true', 'the receipt says it was cancelled');
select is((public.receipt_details(array[tests.id('v7')]) -> 0) ->> 'reverses', (select receipt_number from public.payments where id = tests.id('p7')), 'and the void names it');

-- Dues ------------------------------------------------------------------------
select is(tests.err(w, 'select * from public.students_owing()'), c, 'students_owing: ' || w)
from (values ('anon', '42501'), ('ownerA', 'ok'), ('staffA1', 'ok'), ('staffA2', 'PT403'), ('ownerB', 'ok'), ('teacherT', 'PT403'), ('studentSA', 'PT403')) x (w, c);
select tests.as_user('staffA1');
select results_eq('select full_name, due_piasters, items from public.students_owing()',
  $$values ('Student 2', 40000::bigint, 1), ('Student 3', 34000, 2), ('Student 4', 20000, 1), ('Student 1', 15000, 3), ('Student SA', 10000, 1)$$, 'largest first');
select results_eq($$select full_name, due_piasters from public.students_owing(tests.id('chem'))$$,
  $$values ('Student 2', 40000::bigint), ('Student 1', 5000)$$, 'of a subject, packages included');
select results_eq($$select full_name from public.students_owing(p_after_due => 34000, p_after_id => tests.id('S3'), p_limit => 2)$$,
  $$values ('Student 4'), ('Student 1')$$, 'next page');
select tests.as_user('ownerB');
select is((select count(*)::int from public.students_owing()), 0, 'another center: nobody');

-- Renewals ----------------------------------------------------------------------
select tests.as_postgres();
create function tests.sub(p_student text, p_kind text, p_from integer, p_to integer, p_used integer default 0) returns void
language sql security definer as $$
  insert into public.subscriptions (center_id, student_id, kind, subject_id, subject_price_id, package_version_id, list_price_piasters,
                                    starts_on, ends_on, sessions_total, sessions_used, request_id)
  values (tests.id('A'), tests.id(p_student), p_kind::public.subscription_kind,
          case when p_kind <> 'package' then tests.id('phys') end, case when p_kind <> 'package' then tests.id('pBundle') end,
          case when p_kind = 'package' then tests.id('pkgV') end, 0, tests.today() + p_from, tests.today() + p_to,
          case when p_kind = 'session_bundle' then 5 end, p_used, gen_random_uuid()) $$;
create function tests.renew(p_subject text default null) returns text language sql as $$
  select string_agg(full_name || case when ended then '-' else '+' end, ' ' order by ends_on, subscription_id)
  from public.renewals(case when p_subject is not null then tests.id(p_subject) end)
  where student_number in (2006, 2007, 2008, 2009) $$;
grant execute on function tests.sub(text, text, integer, integer, integer), tests.renew(text) to public;
select is(tests.err(w, 'select * from public.renewals()'), c, 'renewals: ' || w)
from (values ('anon', '42501'), ('ownerA', 'ok'), ('staffA1', 'ok'), ('staffA2', 'PT403'), ('ownerB', 'ok'), ('teacherT', 'PT403'), ('studentSA', 'PT403')) x (w, c);
select tests.sub('S6', 'session_bundle', -10, 20, 1);
select tests.as_user('staffA1');
select is(tests.renew(), null, 'four sessions and 20 days left: not yet');
select tests.sub('S7', 'session_bundle', -10, 20, 3);
select tests.sub('S8', 'session_bundle', -40, -10, 5);
select tests.sub('S9', 'package', -26, 3);
select is(tests.renew(), 'Student 8- Student 9+ Student 7+', 'two sessions left, ended, three days left');
select is(tests.renew('chem'), 'Student 9+', 'of a subject');
select tests.sub('S7', 'session_bundle', 0, 15);
select is(tests.renew(), 'Student 8- Student 9+', 'a new bundle that ends earlier but has sessions counts');
select tests.sub('S9', 'session_bundle', 0, 30);
select is(tests.renew(), 'Student 8- Student 9+', 'only one of the two subjects is covered');
select is(tests.renew('phys'), 'Student 8-', '... and that one is not asked for');
select tests.sub('S8', 'session_bundle', -20, 1, 4);
select is(tests.renew(), 'Student 8+ Student 9+', 'only the latest of a student and subject');
select tests.sub('S8', 'session_bundle', 2, 32);
select is(tests.renew(), 'Student 9+', 'renewed ahead');
select tests.as_postgres();
update public.enrollments set ended_at = now() where student_id = tests.id('S9') and subject_id = tests.id('chem');
select tests.as_user('staffA1');
select is(tests.renew(), null, 'left the subject');
select is((select count(*)::int from public.renewals(p_after_ends => tests.today() + 60)), 0, 'after the last');

-- Everything still adds up ---------------------------------------------------------
select tests.as_postgres();
select is((select sum(amount_piasters) from public.payments), (select sum(gross_piasters) from public.revenue_allocations), 'payments = allocations');
select is((select sum(amount_piasters) from public.payments), (select sum(amount_piasters) from public.cashbox_transactions), 'payments = cashbox');
select is((select sum(amount_piasters) from public.payments), (select sum(paid_piasters) from public.subscriptions), 'payments = paid');
select is((select max(receipt_seq) from public.payments), (select count(*) from public.payments), 'no gap in the receipts');
select * from finish();
rollback;
