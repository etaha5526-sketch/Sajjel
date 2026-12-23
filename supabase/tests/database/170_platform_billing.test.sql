-- Platform billing (step 18): what counts, tiers, month close, frozen months,
-- payments, and who may see or do what.
begin;
select * from no_plan();
select tests.seed_world();
create function tests.err(p_who text, p_sql text) returns text language plpgsql as $$
begin
  perform tests.as_user(p_who, 'aal2');
  execute p_sql;
  perform tests.as_postgres();
  return 'ok';
exception when others then perform tests.as_postgres(); return sqlstate; end $$;
create function tests.ask(p_who text, p_sql text) returns jsonb language plpgsql as $$
declare r jsonb;
begin
  perform tests.as_user(p_who, 'aal2');
  execute 'select to_jsonb(' || p_sql || ')' into r;
  perform tests.as_postgres();
  return r;
end $$;
create function tests.rows(p_who text, p_sql text) returns jsonb language plpgsql as $$
declare r jsonb;
begin
  perform tests.as_user(p_who, 'aal2');
  execute 'select coalesce(jsonb_agg(to_jsonb(x)), ''[]'') from ' || p_sql || ' x' into r;
  perform tests.as_postgres();
  return r;
end $$;
create function tests.put(p_key text, p_id uuid) returns uuid language sql security definer as $$ insert into tests.fx values (p_key, p_id) returning id $$;
grant execute on all functions in schema tests to public;
do $$ begin
  for m in 3..4 loop
    execute format('create table if not exists private.t_attendance_%s partition of public.attendance for values from (%L) to (%L)', m, make_date(2026, m, 1), make_date(2026, m + 1, 1));
    execute format('create table if not exists private.t_outbox_%s partition of public.notification_outbox for values from (%L) to (%L)', m, make_date(2026, m, 1), make_date(2026, m + 1, 1));
  end loop;
end $$;

-- --- world: six subjects, two packages, months of 2026 -----------------------
insert into public.subjects (id, center_id, name) select tests.put('M' || n, gen_random_uuid()), tests.id('A'), 'مادة ' || n from generate_series(1, 6) n;
insert into public.subject_prices (id, center_id, subject_id, model, amount_piasters, sessions_count, validity_days)
select tests.put('P' || n || m, gen_random_uuid()), tests.id('A'), tests.id('M' || n), m, 1000, case m when 'session_bundle' then 5 end, case m when 'session_bundle' then 45 end
from generate_series(1, 6) n, unnest(enum_range(null::public.price_model)) m;
insert into public.packages (id, center_id, name) values (tests.put('pkg', gen_random_uuid()), tests.id('A'), 'باكدج');
insert into public.package_versions (id, center_id, package_id, price_piasters, validity_days) values (tests.put('pkgV', gen_random_uuid()), tests.id('A'), tests.id('pkg'), 1000, 30);
insert into public.package_subjects (package_version_id, subject_id, center_id, share_bp)
select tests.id('pkgV'), tests.id('M' || n), tests.id('A'), case n when 1 then 5000 else 1000 end from generate_series(1, 6) n;
insert into public.students (id, center_id, student_number, full_name)
select tests.put('K' || n, gen_random_uuid()), tests.id('A'), 900000 + n, 'طالب ' || n from generate_series(1, 9) n;

create function tests.sub(p_student text, p_kind text, p_subject text, p_from date, p_to date, p_cancelled timestamptz default null, p_created timestamptz default '2026-01-01 10:00+02')
returns void language sql security definer as $$
  insert into public.subscriptions (center_id, student_id, kind, subject_id, subject_price_id, package_version_id, list_price_piasters, starts_on, ends_on,
    sessions_total, request_id, created_at, cancelled_at, cancel_reason)
  values (tests.id('A'), tests.id(p_student), p_kind::public.subscription_kind, case when p_kind <> 'package' then tests.id(p_subject) end,
    case when p_kind <> 'package' then tests.id(replace(p_subject, 'M', 'P') || p_kind) end, case when p_kind = 'package' then tests.id('pkgV') end,
    1000, p_from, p_to, case when p_kind in ('session_bundle', 'per_session') then 5 end, gen_random_uuid(), p_created, p_cancelled,
    case when p_cancelled is not null then 'سبب' end) $$;
create function tests.pairs(p_month date) returns integer language sql security definer as $$ select count(*)::integer from private.center_usage(tests.id('A'), p_month) $$;
create function tests.pairs_of(p_student text, p_month date) returns integer language sql security definer as
  $$ select count(*)::integer from private.center_usage(tests.id('A'), p_month) u where u.student_id = tests.id(p_student) $$;
create function tests.attend(p_student text, p_subject text, p_day date, p_status text) returns void language plpgsql security definer as $$
declare v uuid; v_at timestamptz := p_day::timestamp at time zone 'Africa/Cairo' + interval '17 hours' + (select count(*) from public.class_sessions) * interval '1 second';
begin
  insert into public.class_sessions (center_id, subject_id, starts_at, ends_at) values (tests.id('A'), tests.id(p_subject), v_at, v_at + interval '1 hour') returning id into v;
  insert into public.attendance (center_id, session_id, business_date, subject_id, student_id, status, method, recorded_at)
  values (tests.id('A'), v, p_day, tests.id(p_subject), tests.id(p_student), p_status::public.attendance_status, 'manual', v_at);
end $$;

-- --- what counts --------------------------------------------------------------
select tests.sub('K1', 'package', null, '2026-03-10', '2026-04-08');
select is(tests.pairs_of('K1', '2026-03-01'), 6, 'a student in six subjects counts six');
select is(tests.pairs_of('K1', '2026-04-01'), 6, 'and again in the next month the package touches');
select is(tests.pairs_of('K1', '2026-05-01') + tests.pairs_of('K1', '2026-02-01'), 0, 'not outside it');
select tests.sub('K1', 'monthly', 'M1', '2026-03-01', '2026-03-31');
select tests.sub('K1', 'session_bundle', 'M1', '2026-03-05', '2026-03-20');
select tests.attend('K1', 'M1', '2026-03-12', 'present');
select is(tests.pairs_of('K1', '2026-03-01'), 6, 'the same pair counts once, however often it was bought');
select tests.sub('K2', 'session_bundle', 'M2', '2026-03-31', '2026-05-01');
select is(array[tests.pairs_of('K2', '2026-02-01'), tests.pairs_of('K2', '2026-03-01'), tests.pairs_of('K2', '2026-04-01'), tests.pairs_of('K2', '2026-05-01'), tests.pairs_of('K2', '2026-06-01')],
  array[0, 1, 1, 1, 0], 'one day in a month is enough');
select tests.sub('K3', 'per_session', 'M3', '2026-03-15', '2026-03-15');
select is(tests.pairs_of('K3', '2026-03-01'), 0, 'paying per session does not count by itself');
select tests.attend('K3', 'M3', '2026-03-15', 'absent');
select is(tests.pairs_of('K3', '2026-03-01'), 0, 'nor does an absence');
select tests.attend('K3', 'M3', '2026-03-31', 'present');
select tests.attend('K3', 'M3', '2026-03-22', 'present');
select is(tests.pairs_of('K3', '2026-03-01'), 1, 'attending does, once');
select is(tests.pairs_of('K3', '2026-04-01'), 0, 'the last day belongs to its own month');
select tests.sub('K4', 'monthly', 'M4', '2026-03-01', '2026-03-31', '2026-03-01 20:00+02', '2026-03-01 10:00+02');
select is(tests.pairs_of('K4', '2026-03-01'), 0, 'a sale taken back within a day was a mistake');
select tests.sub('K5', 'package', null, '2026-03-20', '2026-05-18', '2026-04-10 12:00+02', '2026-03-20 10:00+02');
select is(array[tests.pairs_of('K5', '2026-03-01'), tests.pairs_of('K5', '2026-04-01'), tests.pairs_of('K5', '2026-05-01')], array[6, 6, 0], 'a later cancel counts up to its own month');
select is(tests.pairs('2026-03-01'), 14, 'March: 6 + 1 + 1 + 6');

-- --- terms --------------------------------------------------------------------
insert into public.platform_plans (id, name) values (tests.put('plan', gen_random_uuid()), 'Standard');
insert into public.platform_plan_versions (id, plan_id, valid_from, valid_to, whatsapp_piasters) values
  (tests.put('v1', gen_random_uuid()), tests.id('plan'), '2026-01-01', '2026-04-15', 75), (tests.put('v2', gen_random_uuid()), tests.id('plan'), '2026-04-15', null, 100);
insert into public.platform_plan_tiers (plan_version_id, above, unit_piasters) values
  (tests.id('v1'), 0, 1000), (tests.id('v1'), 12, 801), (tests.id('v2'), 0, 2000);
select throws_ok($$select private.issue_invoice(tests.id('A'), '2026-03-01')$$, 'PT409', null, 'no plan, no invoice');
select is(private.issue_due_invoices(tests.id('A'), '2026-12-05'), 0, 'a center without a plan is not billed');
insert into public.center_plans (center_id, plan_id, discount_bp, created_at) values (tests.id('A'), tests.id('plan'), 1000, '2026-03-20 10:00+02');
select is(private.first_billed_month(tests.id('A')), '2026-03-01'::date, 'billing starts in the month of the first plan');
select results_eq($$select version_id, discount_bp, subscriptions, discount, total from (values (12), (13)) x (c), private.bill(tests.id('A'), '2026-03-01', c) order by c$$,
  $$values (tests.id('v1'), 1000, 12000::bigint, 1200::bigint, 10800::bigint), (tests.id('v1'), 1000, 12801::bigint, 1280::bigint, 11521::bigint)$$,
  'tier boundary: the lower price only after the twelfth; ten percent off, rounded to a piaster');

-- Two messages of March cost what they cost when they were accepted.
insert into public.guardian_contacts (id, center_id, student_id, full_name, phone) values (tests.put('gk', gen_random_uuid()), tests.id('A'), tests.id('K1'), 'ولي أمر', '01000000009');
insert into public.notification_outbox (created_at, center_id, student_id, guardian_contact_id, kind, status, sent_at, cost_piasters)
select x.at, tests.id('A'), tests.id('K1'), tests.id('gk'), 'weekly_report', 'delivered', x.at, 75
from (values ('2026-03-06 18:00+02'::timestamptz), ('2026-03-31 23:59+02'), ('2026-04-01 00:01+02')) x (at);

-- --- month close --------------------------------------------------------------
select is(private.issue_due_invoices(tests.id('A'), '2026-04-04'), 0, 'not before the fifth');
select throws_ok($$select private.issue_invoice(tests.id('A'), '2026-04-01')$$, 'PT409', null, 'months are billed in order');
select is(private.issue_due_invoices(tests.id('A'), '2026-04-05'), 1, 'March is billed on the fifth of April');
create temp table march as select * from public.platform_invoices where center_id = tests.id('A') and month = '2026-03-01';
select results_eq($$select subscriptions_count, subscriptions_piasters, whatsapp_count, whatsapp_piasters, discount_piasters, total_piasters, plan_version_id, invoice_seq from march$$,
  $$values (14, 13602::bigint, 2, 150::bigint, 1360::bigint, 12392::bigint, tests.id('v1'), 1::bigint)$$, 'fourteen pairs, two messages, the discount on subscriptions only');
select is((select count(*)::integer from public.billing_usage where center_id = tests.id('A') and month = '2026-03-01'), 14, 'the usage is kept');
select is(private.issue_invoice(tests.id('A'), '2026-03-01'), (select id from march), 'billing again gives the same invoice');
select is(private.issue_due_invoices(tests.id('A'), '2026-04-05'), 0, 'and the job has nothing left to do');
select tests.sub('K6', 'package', null, '2026-03-01', '2026-03-31');
select tests.attend('K7', 'M1', '2026-03-29', 'present');
select private.issue_due_invoices(tests.id('A'), '2026-04-20');
select results_eq($$select * from public.platform_invoices where center_id = tests.id('A') and month = '2026-03-01'$$, $$select * from march$$, 'a billed month never changes');
select throws_ok($$insert into public.billing_usage (center_id, month, student_id, subject_id) values (tests.id('A'), '2026-03-01', tests.id('K7'), tests.id('M1'))$$, 'PT409', null, 'nor does its usage');
select throws_ok('update public.platform_invoices set total_piasters = 0', 'PT403', null, 'an invoice cannot be edited');
select is(private.issue_due_invoices(tests.id('A'), '2026-07-05'), 3, 'missed months are made up, oldest first');
select results_eq($$select month, subscriptions_count, plan_version_id, invoice_seq, total_piasters from public.platform_invoices where center_id = tests.id('A') and month > '2026-03-01' order by month$$,
  $$values ('2026-04-01'::date, 13, tests.id('v1'), 2::bigint, 11596::bigint), ('2026-05-01', 1, tests.id('v2'), 3::bigint, 1800::bigint), ('2026-06-01', 0, tests.id('v2'), 4::bigint, 0::bigint)$$,
  'April at the old price with its message, May at the new one, June empty');
select is_empty($$select * from private.reconcile_billing(tests.id('A'), '2026-01-01')$$, 'invoices agree with their usage and terms');
select throws_ok($$select private.issue_invoice(tests.id('A'), date_trunc('month', private.billing_today())::date)$$, 'PT409', null, 'the running month is never billed');

-- A center locked for a whole month owes nothing for it.
select is(tests.err('admin', $$select public.admin_set_center_status(tests.id('B'), 'suspended')$$), 'ok', 'lock');
select is((select count(*)::integer from private.center_suspensions where center_id = tests.id('B') and ended_at is null), 1, 'the lock is written down');
select is(tests.err('admin', $$select public.admin_set_center_status(tests.id('B'), 'active')$$), 'ok', 'unlock');
select is((select count(*)::integer from private.center_suspensions where center_id = tests.id('B') and ended_at is null), 0, 'and its end');
insert into private.center_suspensions values (tests.id('A'), '2026-03-01 00:00+02', '2026-04-01 00:00+02');
select is(tests.pairs('2026-03-01'), 0, 'locked from the first to the last day');
update private.center_suspensions set started_at = '2026-03-02' where center_id = tests.id('A');
select is(tests.pairs('2026-03-01'), 21, 'locked for a part of it: billed');

-- --- payments -----------------------------------------------------------------
select tests.put('inv', (select id from march)), tests.put('req', gen_random_uuid());
create function tests.pay(p_amount bigint, p_request uuid default gen_random_uuid(), p_who text default 'admin') returns text language sql as
  $$ select tests.err(p_who, format('select public.admin_pay_invoice(tests.id(''inv''), %s, ''bank'', %L)', coalesce(p_amount::text, 'null'), p_request)) $$;
create function tests.state() returns text language sql as $$ select tests.ask('admin', 'public.admin_invoice(tests.id(''inv''))') ->> 'state' $$;
select is(tests.state(), 'issued', 'not paid yet');
select is(array[tests.pay(0), tests.pay(null), tests.pay(12393)], array['PT422', 'PT422', 'PT422'], 'nothing, or more than what is due');
select is(array[tests.pay(12000, tests.id('req')), tests.pay(12000, tests.id('req')), tests.pay(5, tests.id('req'))], array['ok', 'ok', 'PT409'], 'the same request pays once');
select is((select sum(amount_piasters) from public.platform_invoice_payments where invoice_id = tests.id('inv')), 12000::numeric, 'a part is paid');
select is(array[tests.state(), tests.pay(393), tests.pay(392), tests.state()], array['issued', 'PT422', 'ok', 'paid'], 'the rest makes it paid');
select tests.put('pay1', (select id from public.platform_invoice_payments where request_id = tests.id('req')));
select is(array[tests.err('admin', $$select public.admin_undo_invoice_payment(tests.id('pay1'), ' ')$$), tests.err('admin', $$select public.admin_undo_invoice_payment(tests.id('pay1'), 'تحويل غلط')$$),
  tests.err('admin', $$select public.admin_undo_invoice_payment(tests.id('pay1'), 'تحويل غلط')$$), tests.err('admin', $$select public.admin_undo_invoice_payment(tests.id('inv'), 'تحويل غلط')$$)],
  array['PT422', 'ok', 'PT409', 'PT404'], 'taken back once, with a reason');
select is(tests.err('admin', format('select public.admin_undo_invoice_payment(%L, ''تحويل غلط'')', (select id from public.platform_invoice_payments where kind = 'reversal'))), 'PT404', 'an undo cannot be undone');
select is(tests.state(), 'issued', 'open again');
select throws_ok('delete from public.platform_invoice_payments', 'PT403', null, 'payments stay');
select is((select count(*)::integer from public.audit_log where center_id = tests.id('A') and action in ('invoice.issue', 'invoice.pay', 'invoice.undo_payment')), 4 + 2 + 1, 'every step is audited');

-- --- overdue, days ------------------------------------------------------------
alter table public.platform_invoices disable trigger platform_invoices_immutable;
create function tests.due(p_ago integer) returns void language sql security definer as $$ update public.platform_invoices set due_on = private.billing_today() - p_ago where center_id = tests.id('A') $$;
create function tests.to_lock() returns integer language sql as $$ select jsonb_array_length(tests.ask('admin', 'public.admin_billing()') -> 'to_lock') $$;
select tests.due(0);
select is(tests.state(), 'issued', 'not overdue on the last day');
select tests.due(1);
select is(tests.state(), 'overdue', 'overdue the day after');
select tests.due(14);
select is(tests.to_lock(), 0, 'two weeks of grace');
select tests.due(15);
select is(tests.to_lock(), 1, 'after them the admin is told that he may lock it');
select is(tests.ask('ownerA', 'public.my_billing_due()') ->> 'overdue', 'true', 'the owner sees it too');
select is((tests.ask('ownerA', 'public.my_billing_due()') ->> 'due_piasters')::integer, 12000 + 11596 + 1800, 'and how much');
select is((select status::text from public.centers where id = tests.id('A')), 'active', 'nothing locks a center by itself');

-- --- admin pages --------------------------------------------------------------
select is(tests.ask('admin', 'public.admin_billing()') ->> 'overdue_piasters', '25396', 'overdue in total');
select is(jsonb_array_length(tests.ask('admin', 'public.admin_billing()') -> 'months'), 12, 'twelve months');
select is((tests.ask('admin', 'public.admin_billing()') -> 'months' -> 11 ->> 'collected_piasters')::integer, 392, 'collected this month, less what was taken back');
select is(tests.ask('admin', 'public.admin_billing()') ->> 'no_plan', '1', 'one center without a plan');
select is(jsonb_array_length(tests.rows('admin', 'public.admin_invoices()')), 4, 'all invoices');
select is(tests.rows('admin', 'public.admin_invoices(''paid'')') -> 0 ->> 'month', '2026-06-01', 'an empty bill counts as paid');
select is(jsonb_array_length(tests.rows('admin', 'public.admin_invoices(''overdue'', tests.id(''A''), 3)')), 2, 'filter and next page');
select is(jsonb_array_length(tests.rows('admin', 'public.admin_invoices(null, tests.id(''B''))')), 0, 'of one center');
select is(tests.err('admin', $$select * from public.admin_invoices('x')$$), 'PT422', 'unknown state');
select results_eq($$select r ->> 'name', (r ->> 'subscriptions')::integer, (r ->> 'total_piasters')::integer, r ->> 'invoice_id' is null from jsonb_array_elements(tests.rows('admin', 'public.admin_usage(''2026-03-01'')')) r$$,
  $$values ('Center A', 14, 12392, false), ('Center B', 0, null, true)$$, 'a billed month comes from its invoice; no plan, no amount');
select is(jsonb_array_length(tests.rows('admin', 'public.admin_usage(null, ''Center A'', tests.id(''A''))')), 1, 'next page');
select is(tests.err('admin', $$select * from public.admin_usage('2999-01-01')$$), 'PT422', 'no future months');
select is(tests.ask('admin', 'public.admin_invoice(tests.id(''inv''))') #> '{tiers}', '[{"above": 0, "count": 12, "unit_piasters": 1000}, {"above": 12, "count": 2, "unit_piasters": 801}]'::jsonb, 'how the amount came about');
select is((select sum((s ->> 'count')::integer)::integer from jsonb_array_elements(tests.ask('admin', 'public.admin_invoice(tests.id(''inv''))') -> 'subjects') s), 14, 'the subjects add up');
select is(tests.err('admin', 'select public.admin_invoice(gen_random_uuid())'), 'PT404', 'unknown invoice');

-- --- owner pages --------------------------------------------------------------
select is(jsonb_array_length(tests.rows('ownerA', 'public.my_invoices()')), 4, 'the owner reads his invoices');
select is(tests.rows('ownerA', 'public.my_invoices(''2026-05-01'')') -> 0 ->> 'month', '2026-04-01', 'next page');
select is(tests.ask('ownerA', 'public.my_invoice(tests.id(''inv''))'), tests.ask('admin', 'public.admin_invoice(tests.id(''inv''))'), 'and sees what the admin sees');
select tests.sub('K8', 'monthly', 'M1', date_trunc('month', private.billing_today())::date, private.billing_today() + 5);
select is(tests.ask('ownerA', 'public.my_billing()') #>> '{bill,total_piasters}', ((tests.ask('ownerA', 'public.my_billing()') ->> 'subscriptions')::integer * 1800)::text, 'the running month so far');
select is(tests.ask('ownerB', 'public.my_billing()') -> 'bill', 'null'::jsonb, 'no plan yet');
select is(tests.err('ownerB', 'select public.my_invoice(tests.id(''inv''))'), 'PT404', 'not the invoice of another center');
select is(jsonb_array_length(tests.rows('ownerB', 'public.my_invoices()')), 0, 'nor its list');
select is(tests.err(w, q), 'PT403', w || ' refused: ' || q)
from unnest(array['staffA2', 'teacherT', 'studentSA', 'admin']) w,
     unnest(array['select public.my_billing()', 'select public.my_billing_due()', 'select public.my_invoices()', 'select public.my_invoice(tests.id(''inv''))']) q;
select is(tests.pay(5, gen_random_uuid(), 'ownerA'), 'PT403', 'the owner cannot say that he paid');

-- --- dates set by the admin ---------------------------------------------------
create function tests.more(p_day integer, p_who text default 'admin', p_reason text default 'اتفقنا') returns text language sql as
  $$ select tests.err(p_who, format('select public.admin_extend_invoice(tests.id(''inv''), %L, %L)', private.billing_today() + p_day, p_reason)) $$;
select is(tests.ask('admin', 'public.admin_billing()') -> 'terms', '{"issue_day": 5, "due_days": 10, "grace_days": 14}'::jsonb, 'the dates before any change');
select is(tests.err('admin', format('select public.admin_set_billing_terms(%s)', a)), 'PT422', 'refused: ' || a)
from unnest(array['0, 10, 14', '29, 10, 14', '5, 0, 14', '5, 61, 14', '5, 10, -1', '5, 10, 91', 'null, 10, 14']) a;
select is(tests.err(w, 'select public.admin_set_billing_terms(1, 1, 1)'), 'PT403', w || ' cannot set the dates') from unnest(array['ownerA', 'staffA2', 'teacherT', 'studentSA']) w;
select is(tests.more(5, w), 'PT403', w || ' cannot give more time') from unnest(array['ownerA', 'staffA2', 'teacherT', 'studentSA']) w;
select is(tests.more(5, p_reason => 'x'), 'PT422', 'a reason is needed');
select is(tests.more(-1), 'PT422', 'not in the past');
select is(tests.more(181), 'PT422', 'not without end');
select is(tests.err('admin', 'select public.admin_extend_invoice(gen_random_uuid(), ''2026-12-01'', ''سبب'')'), 'PT404', 'unknown invoice to extend');
select is(tests.state(), 'overdue', 'overdue before');
select is(tests.more(5), 'ok', 'more time');
select is(tests.more(5), 'ok', 'twice is once');
select is((select count(*)::integer from private.invoice_extensions), 1, 'one row');
select is(tests.state(), 'issued', 'not overdue any more');
select is(tests.ask('admin', 'public.admin_invoice(tests.id(''inv''))') ->> 'due_on', (private.billing_today() + 5)::text, 'the new last day');
select is(tests.ask('ownerA', 'public.my_invoice(tests.id(''inv''))') ->> 'lock_on', (private.billing_today() + 19)::text, 'the grace moves with it, and the owner sees it');
select is((select due_on from public.platform_invoices where id = tests.id('inv')), private.billing_today() - 15, 'the invoice itself is as issued');
select is(tests.more(2), 'ok', 'a day set by mistake is set again');
select is(tests.ask('admin', 'public.admin_invoice(tests.id(''inv''))') ->> 'due_on', (private.billing_today() + 2)::text, 'the last one counts');
select throws_ok('delete from private.invoice_extensions', null, null, 'kept for good');
select is(tests.err('admin', 'select public.admin_set_billing_terms(20, 7, 0)'), 'ok', 'new dates');
select is(tests.ask('admin', 'public.admin_invoice(tests.id(''inv''))') ->> 'lock_on', (private.billing_today() + 16)::text, 'an issued invoice keeps its grace');
select is(tests.ask('ownerA', 'public.my_billing()') ->> 'issue_day', '20', 'the owner sees the day');
create function tests.outside(p_center text) returns jsonb language sql as $$ select c -> 'billing' from jsonb_array_elements(tests.rows('admin', 'public.admin_centers()')) c where c ->> 'name' = p_center $$;
select is(tests.outside('Center B'), 'null'::jsonb, 'the list of centers: no plan, no bill');
select is(tests.outside('Center A') - array['due_on'], jsonb_build_object('since', '2026-03-01', 'month', '2026-07-01', 'month_ends', '2026-07-31',
  'invoice_on', greatest('2026-08-20', private.billing_today()), 'plan', tests.outside('Center A') ->> 'plan', 'due_piasters', 25396, 'overdue', true),
  'since when, the next month to bill and what is owed');
select isnt(tests.outside('Center A') ->> 'plan', null, 'with the plan');
select is(tests.ask('admin', 'public.admin_center(tests.id(''A''))') -> 'billing', tests.outside('Center A'), 'the page of the center says the same');
select is(private.issue_due_invoices(tests.id('A'), (select (max(month) + interval '2 months')::date + 18 from public.platform_invoices)), 0, 'nothing on the 19th');
select is((select count(*)::integer from public.audit_log where action in ('billing_terms.set', 'invoice.extend')), 3, 'audited');

select * from finish();
rollback;
