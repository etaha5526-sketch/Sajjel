-- Subscriptions, payments, receipts, allocations, cashbox: money math,
-- immutability, permission matrix, cross-tenant isolation.
begin;
set search_path = public, extensions;
select no_plan();
select tests.seed_world();

create function tests.remember(p_key text, p_id uuid) returns uuid
language sql security definer as $$ insert into tests.fx values (p_key, p_id) returning id $$;
-- What each payment row left with teacher / center / pending, as "t/c/p".
create function tests.shares(p_payment uuid) returns text
language sql security definer as $$
  select sum(teacher_piasters) || '/' || sum(center_piasters) || '/' || sum(pending_piasters)
  from public.revenue_allocations where origin_payment_id = p_payment $$;
create function tests.today() returns date
language sql security definer as $$ select private.center_today(tests.id('A')) $$;
grant execute on all functions in schema tests to anon, authenticated, service_role;

select tests.as_postgres();
insert into public.staff_permissions (center_id, user_id, permission) values
  (tests.id('A'), tests.id('staffA1'), 'payments.collect'),
  (tests.id('A'), tests.id('staffA2'), 'payments.void'),
  (tests.id('B'), tests.id('staffB1'), 'payments.collect'),
  (tests.id('B'), tests.id('staffB1'), 'payments.void'),
  (tests.id('B'), tests.id('staffB1'), 'accounting.view'),
  (tests.id('B'), tests.id('staffB1'), 'cashbox.manage');

-- ============================================================== split math
select is(private.split_piasters(100, array[1, 1, 1]), array[34, 33, 33]::bigint[], 'largest remainder, ties go first');
select is(private.split_piasters(1, array[3333, 3333, 3334]), array[0, 0, 1]::bigint[], 'one piaster is never lost');
select is(private.split_piasters(100000000, array[1, 9999]), array[10000, 99990000]::bigint[], 'large amounts');
select ok((select bool_and((select sum(x) from unnest(private.split_piasters(a, w)) x) = a
                           and (select bool_and(x >= 0) from unnest(private.split_piasters(a, w)) x))
           from (select (random() * 1e8)::bigint as a,
                        array[1 + (random() * 9999)::int, 1 + (random() * 9999)::int, (random() * 9999)::int]::bigint[] as w
                 from generate_series(1, 2000)) r), 'parts always total the amount (2000 random cases)');

-- ================================================================== catalog
select tests.as_user('ownerA');
select tests.remember('phy', public.save_subject('Physics', null, tests.id('teacherT')));
select tests.remember('art', public.save_subject('Art'));
select tests.remember('pSession', public.set_subject_price(tests.id('phy'), 'per_session', 5000));
select tests.remember('pBundle', public.set_subject_price(tests.id('phy'), 'session_bundle', 20001, 5, 30));
select tests.remember('pMonth', public.set_subject_price(tests.id('phy'), 'monthly', 30000));
select tests.remember('pArt', public.set_subject_price(tests.id('art'), 'monthly', 10000));
select tests.remember('pkg', public.save_package('Both', 33333, 30, jsonb_build_array(
  jsonb_build_object('subject_id', tests.id('phy'), 'share_bp', 6000), jsonb_build_object('subject_id', tests.id('art'), 'share_bp', 4000))));
select tests.as_postgres();
select tests.remember('pkgV', (select id from public.package_versions where package_id = tests.id('pkg')));

-- ==================================================== selling, no agreed share yet
select tests.as_user('staffA1');
select tests.remember('m1', gen_random_uuid());
select is((select remaining_piasters from public.sell_subscription(tests.id('SA'), tests.id('m1'), tests.id('pMonth'), p_pay_piasters => 10000)),
  20000::bigint, 'staff with payments.collect: sells a month, partly paid');
select is((select count(*)::int from public.sell_subscription(tests.id('SA'), tests.id('m1'), tests.id('pMonth'), p_pay_piasters => 10000)), 1, 'a retry succeeds');
select is((select count(*)::int from public.payments), 1, '... and charges nothing twice');
select results_eq('select starts_on, ends_on, paid_piasters, price_piasters from public.subscriptions',
  $$select date_trunc('month', tests.today())::date, (date_trunc('month', tests.today()) + interval '1 month')::date - 1, 10000::bigint, 30000::bigint$$,
  'monthly covers the calendar month');
select throws_ok($$select * from public.sell_subscription(tests.id('SA'), gen_random_uuid(), tests.id('pMonth'))$$, 'PT409', null, 'same month cannot be sold twice');
select lives_ok($$select * from public.sell_subscription(tests.id('SA'), gen_random_uuid(), tests.id('pMonth'),
  p_starts_on => (date_trunc('month', tests.today()) + interval '1 month')::date)$$, 'next month can be sold early');
select throws_ok($$select * from public.sell_subscription(tests.id('SA'), gen_random_uuid(), tests.id('pMonth'), p_starts_on => tests.today() - 40)$$,
  'PT422', null, 'a past month cannot be sold');
select throws_ok($$select * from public.sell_subscription(tests.id('SA'), tests.id('m1'), tests.id('pSession'))$$, 'PT409', null, 'a request id cannot be reused for another sale');
select is((select count(*)::int from public.subscriptions where kind = 'per_session'), 0, 'nothing was created by it');

select tests.as_postgres();
select tests.remember('pay1', (select id from public.payments));
select tests.remember('sub1', (select subscription_id from public.payments));
select is(tests.shares(tests.id('pay1')), '0/0/10000', 'no agreed share: collected, all pending');
select is((select count(*)::int from public.enrollments where student_id = tests.id('SA') and ended_at is null), 1, 'the sale enrolls the student');

-- Rest of the amount, over-payment, bad input
select tests.as_user('staffA1');
select throws_ok($$select * from public.collect_payment(tests.id('sub1'), 20001, 'cash', gen_random_uuid())$$, 'PT422', null, 'over-payment refused');
select throws_ok($$select * from public.collect_payment(tests.id('sub1'), 0, 'cash', gen_random_uuid())$$, 'PT422', null, 'zero refused');
select throws_ok($$select * from public.collect_payment(tests.id('sub1'), -5, 'cash', gen_random_uuid())$$, 'PT422', null, 'negative refused');
select throws_ok($$select * from public.collect_payment(tests.id('sub1'), 5, 'cash', null)$$, 'PT422', null, 'request id is required');
select tests.remember('pay2', (select payment_id from public.collect_payment(tests.id('sub1'), 20000, 'wallet', gen_random_uuid())));
select results_eq('select receipt_seq, receipt_number from public.payments order by receipt_seq',
  $$select n, extract(year from tests.today())::int || '-' || n from generate_series(1::bigint, 2) n$$, 'receipts are numbered 1, 2 per year');

-- ================================================== the owner sets the share: pending resolves
select tests.as_user('ownerA');
select lives_ok($$select public.set_teacher_agreement(tests.id('teacherT'), 6000)$$, 'owner sets 60%');
select tests.as_postgres();
select is(tests.shares(tests.id('pay1')), '6000/4000/0', 'pending money is split by new rows');
select is((select count(*)::int from public.revenue_allocations where origin_payment_id = tests.id('pay1')), 2, 'the original row stays as it was');
select is(private.resolve_pending_shares(tests.id('A'), tests.id('teacherT')), 0, 'resolving again does nothing');

-- ================================================================ discounts
select tests.as_user('staffA1');
select throws_ok($$select * from public.sell_subscription(tests.id('SA'), gen_random_uuid(), tests.id('pBundle'), p_discount_piasters => 1, p_discount_reason => 'sibling')$$,
  'PT403', null, 'staff cannot give a discount');
select tests.as_user('ownerA');
select throws_ok($$select * from public.sell_subscription(tests.id('SA'), gen_random_uuid(), tests.id('pBundle'), p_discount_piasters => 1)$$, 'PT422', null, 'a discount needs a reason');
select throws_ok($$select * from public.sell_subscription(tests.id('SA'), gen_random_uuid(), tests.id('pBundle'), p_discount_piasters => 20002, p_discount_reason => 'sibling')$$, 'PT422', null, 'discount above the price refused');
select tests.remember('bundle', (select subscription_id from public.sell_subscription(tests.id('SA'), gen_random_uuid(), tests.id('pBundle'),
  p_discount_piasters => 5000, p_discount_reason => 'sibling', p_pay_piasters => 15001)));
select results_eq($$select price_piasters, paid_piasters, sessions_total, ends_on - starts_on from public.subscriptions where id = tests.id('bundle')$$,
  $$values (15001::bigint, 15001::bigint, 5, 29)$$, 'discounted bundle: 5 sessions, 30 days');
select lives_ok($$select * from public.sell_subscription(tests.id('SA'), gen_random_uuid(), tests.id('pArt'), p_discount_piasters => 10000, p_discount_reason => 'full waiver')$$, 'full waiver');
select tests.as_postgres();
select is(tests.shares((select id from public.payments where subscription_id = tests.id('bundle'))), '9001/6000/0', 'shares are computed on what was paid');

-- ================================================================= packages
select tests.as_user('staffA1');
select tests.remember('payP', (select payment_id from public.sell_subscription(tests.id('SA'), gen_random_uuid(), p_package_version_id => tests.id('pkgV'), p_pay_piasters => 33333)));
select tests.as_postgres();
select results_eq($$select subject_id, gross_piasters, teacher_piasters, center_piasters from public.revenue_allocations where payment_id = tests.id('payP') order by gross_piasters desc$$,
  $$values (tests.id('phy'), 20000::bigint, 12000::bigint, 8000::bigint), (tests.id('art'), 13333::bigint, 0::bigint, 13333::bigint)$$,
  'package split by its percentages; a subject without a teacher goes to the center');

-- A changed price or package cannot be sold with stale terms.
select tests.as_user('ownerA');
select public.set_subject_price(tests.id('phy'), 'per_session', 6000);
select tests.as_user('staffA1');
select throws_ok($$select * from public.sell_subscription(tests.id('SA'), gen_random_uuid(), tests.id('pSession'))$$, 'PT409', null, 'old price refused');

-- ======================================================= refund, void, cancel
select throws_ok($$select * from public.refund_payment(tests.id('payP'), 'left the center', gen_random_uuid())$$, 'PT403', null, 'collecting staff cannot refund');
select throws_ok($$select * from public.void_payment(tests.id('payP'), 'typing mistake', gen_random_uuid())$$, 'PT403', null, 'collecting staff cannot void');
select tests.as_user('staffA2');
select throws_ok($$select * from public.collect_payment(tests.id('sub1'), 1, 'cash', gen_random_uuid())$$, 'PT403', null, 'void permission alone cannot collect');
select throws_ok($$select * from public.refund_payment(tests.id('payP'), ' ', gen_random_uuid())$$, 'PT422', null, 'a reason is mandatory');
select throws_ok($$select * from public.refund_payment(tests.id('payP'), 'left the center', gen_random_uuid(), 33334)$$, 'PT422', null, 'cannot refund more than was paid');
select throws_ok($$select * from public.refund_payment(tests.id('payP'), 'left the center', gen_random_uuid(), 0)$$, 'PT422', null, 'zero refund refused');
select tests.remember('rq', gen_random_uuid());
select tests.remember('ref1', (select payment_id from public.refund_payment(tests.id('payP'), 'left the center', tests.id('rq'), 10000)));
select is((select payment_id from public.refund_payment(tests.id('payP'), 'left the center', tests.id('rq'), 10000)), tests.id('ref1'), 'refund retry returns the same receipt');
select tests.as_postgres();
select is(tests.shares(tests.id('payP')), '8400/14933/0', 'partial refund takes from everyone in proportion');
select ok((select cancelled_at is not null and paid_piasters = 23333 from public.subscriptions where id = (select subscription_id from public.payments where id = tests.id('payP'))),
  'the refunded subscription stops');
select tests.as_user('staffA2');
select throws_ok($$select * from public.void_payment(tests.id('payP'), 'typing mistake', gen_random_uuid())$$, 'PT409', null, 'a partly refunded payment cannot be voided');
select lives_ok($$select * from public.refund_payment(tests.id('payP'), 'left the center', gen_random_uuid())$$, 'the rest can be refunded');
select throws_ok($$select * from public.refund_payment(tests.id('payP'), 'left the center', gen_random_uuid())$$, 'PT409', null, 'nothing is left to refund');
select throws_ok($$select * from public.refund_payment(tests.id('ref1'), 'left the center', gen_random_uuid())$$, 'PT404', null, 'a refund cannot be refunded');
select tests.as_postgres();
select is(tests.shares(tests.id('payP')), '0/0/0', 'a full reversal is exact');
select tests.as_user('staffA1');
select throws_ok($$select * from public.collect_payment((select subscription_id from public.payments where id = tests.id('payP')), 1, 'cash', gen_random_uuid())$$,
  'PT409', null, 'cannot collect on a stopped subscription');

select tests.as_user('staffA2');
select is((select remaining_piasters from public.void_payment(tests.id('pay2'), 'typing mistake', gen_random_uuid())), 20000::bigint, 'void: the amount is due again');
select throws_ok($$select * from public.void_payment(tests.id('pay2'), 'typing mistake', gen_random_uuid())$$, 'PT409', null, 'double void refused');
select is((select method from public.payments where reverses_payment_id = tests.id('pay2')), 'wallet'::public.payment_method, 'the void uses the original method');
select ok((select cancelled_at is null from public.subscriptions where id = tests.id('sub1')), 'the subscription stays active after a void');
select throws_ok($$select public.cancel_subscription(tests.id('sub1'), 'wrong student')$$, 'PT409', null, 'cannot cancel while money is in it');
select lives_ok($$select public.cancel_subscription((select id from public.subscriptions where kind = 'monthly' and paid_piasters = 0 and price_piasters > 0), 'wrong student')$$, 'an unpaid sale can be cancelled');
select tests.as_postgres();
select is(tests.shares(tests.id('pay2')), '0/0/0', 'void mirrors the allocations');

-- ================================================================ reconciliation
select is((select sum(amount_piasters) from public.payments), (select sum(gross_piasters) from public.revenue_allocations), 'payments = allocations');
select is((select sum(amount_piasters) from public.payments), (select sum(amount_piasters) from public.cashbox_transactions), 'payments = cashbox');
select is((select sum(amount_piasters) from public.payments), (select sum(paid_piasters) from public.subscriptions), 'payments = paid on subscriptions');
select ok((select max(receipt_seq) = count(*) and min(receipt_seq) = 1 from public.payments), 'receipt numbers have no gap');

-- A payment without its allocations or cashbox entry cannot be committed.
select throws_ok($$do $x$ begin
  insert into public.payments (center_id, student_id, subscription_id, kind, amount_piasters, method, business_date, receipt_year, receipt_seq, request_id, collected_by)
  values (tests.id('A'), tests.id('SA'), tests.id('sub1'), 'payment', 5, 'cash', current_date, 1999, 1, gen_random_uuid(), tests.id('ownerA'));
  set constraints all immediate;
end $x$ $$, 'PT422', null, 'an unposted payment is refused');
set constraints all immediate; -- everything posted so far passes the same check
set constraints all deferred;

-- ================================================================ immutability (even for the table owner)
select throws_ok('update public.payments set amount_piasters = 1', 'PT403', null, 'payments cannot be edited');
select throws_ok('delete from public.payments', 'PT403', null, 'payments cannot be deleted');
select throws_ok('update public.revenue_allocations set business_date = current_date', 'PT403', null, 'allocations cannot be edited');
select throws_ok('delete from public.revenue_allocations', 'PT403', null, 'allocations cannot be deleted');
select throws_ok('update public.cashbox_transactions set note = null', 'PT403', null, 'cashbox entries cannot be edited');
select throws_ok('delete from public.cashbox_transactions', 'PT403', null, 'cashbox entries cannot be deleted');
select throws_ok($$update public.subscriptions set ends_on = ends_on + 1$$, 'PT403', null, 'subscription terms cannot be edited');
select throws_ok($$update public.subscriptions set cancelled_at = null, cancel_reason = null where cancelled_at is not null$$, 'PT403', null, 'a cancellation is final');
select throws_ok('delete from public.subscriptions', 'PT403', null, 'subscriptions cannot be deleted');

-- ============================================================ closed cashbox day
insert into public.cashbox_days (center_id, business_date, opening_cash_piasters, expected_cash_piasters, counted_cash_piasters, electronic_piasters, closed_by)
values (tests.id('A'), tests.today(), 0, 100, 90, 0, tests.id('ownerA'));
select is((select difference_piasters from public.cashbox_days), -10::bigint, 'difference is counted minus expected');
select throws_ok($$insert into public.cashbox_transactions (center_id, business_date, kind, method, amount_piasters, created_by)
  values (tests.id('A'), tests.today(), 'income', 'cash', 5, tests.id('ownerA'))$$, 'PT409', null, 'a closed day takes no entries');
select throws_ok('update public.cashbox_days set counted_cash_piasters = 100', 'PT403', null, 'a closed day cannot be edited');
select throws_ok($$insert into public.cashbox_transactions (center_id, business_date, kind, method, amount_piasters, created_by)
  values (tests.id('A'), tests.today() + 1, 'expense', 'cash', 5, tests.id('ownerA'))$$, '23514', null, 'an expense must be negative');
select tests.as_user('staffA1');
select lives_ok($$select * from public.collect_payment(tests.id('sub1'), 500, 'cash', gen_random_uuid())$$, 'collecting still works after the close');
select tests.as_postgres();
select ok(exists (select 1 from public.cashbox_transactions where amount_piasters = 500 and business_date = tests.today() + 1), '... and lands in the next open day');

-- ============================================================ archive guard
select tests.as_user('ownerA');
select public.archive_package(tests.id('pkg'));
select throws_ok($$select public.archive_subject(tests.id('phy'))$$, 'PT409', null, 'a subject with active subscriptions cannot be archived');

-- ================================================================ who can read / write
select tests.as_user('studentSA');
select ok((select count(*) from public.payments) > 0 and (select bool_and(student_id = tests.id('SA')) from public.payments), 'student: reads his own receipts');
select ok((select count(*) from public.subscriptions) > 0, 'student: reads his own subscriptions');
select is_empty('select id from public.revenue_allocations', 'student: no allocations');
select throws_ok($$select * from public.collect_payment(tests.id('sub1'), 1, 'cash', gen_random_uuid())$$, 'PT403', null, 'student: cannot collect');
select tests.as_user('studentSB');
select is_empty('select id from public.payments', 'other student: sees nothing');
select is_empty('select id from public.subscriptions', 'other student: sees no subscription');

create temp table money_tables as select unnest(array['subscriptions', 'payments', 'revenue_allocations', 'cashbox_transactions', 'cashbox_days']) as t;
select tests.as_postgres();
grant select on money_tables to authenticated;
create function tests.visible(p_table text) returns bigint language plpgsql as $$
declare n bigint; begin execute format('select count(*) from public.%I', p_table) into n; return n; end $$;
grant execute on function tests.visible(text) to authenticated;
select tests.as_user('teacherT');
select is(tests.visible(t), 0::bigint, 'teacher: no raw rows in ' || t) from money_tables;
select tests.as_user('admin', 'aal2');
select is(tests.visible(t), 0::bigint, 'admin: no center money in ' || t) from money_tables;
select tests.as_user('staffA3');
select is(tests.visible(t), 0::bigint, 'staff without permission: nothing in ' || t) from money_tables;
select tests.as_user('staffB1');
select is(tests.visible(t), 0::bigint, 'center B staff with every money permission: nothing of A in ' || t) from money_tables;
select tests.as_user('staffA1');
select ok(tests.visible('payments') > 0 and tests.visible('subscriptions') > 0, 'collecting staff: reads payments and subscriptions');
select ok(tests.visible('revenue_allocations') = 0 and tests.visible('cashbox_transactions') = 0, 'collecting staff: no allocations, no cashbox');
select tests.as_user('ownerA');
select ok(tests.visible(t) > 0, 'owner: reads ' || t) from money_tables;
select tests.as_user('staffB1');
select throws_ok($$select * from public.collect_payment(tests.id('sub1'), 1, 'cash', gen_random_uuid())$$, 'PT404', null, 'center B: cannot collect for A');
select throws_ok($$select * from public.refund_payment(tests.id('pay1'), 'steal it', gen_random_uuid())$$, 'PT404', null, 'center B: cannot refund for A');
select throws_ok($$select public.cancel_subscription(tests.id('sub1'), 'steal it')$$, 'PT404', null, 'center B: cannot cancel for A');
select throws_ok($$select * from public.sell_subscription(tests.id('SA'), gen_random_uuid(), tests.id('pMonth'))$$, 'PT404', null, 'center B: cannot sell to a student of A');
select throws_ok($$select * from public.sell_subscription(tests.id('SB'), gen_random_uuid(), tests.id('pMonth'))$$, 'PT404', null, 'center B: cannot use a price of A');
select throws_ok($$select * from public.sell_subscription(tests.id('SB'), gen_random_uuid(), p_package_version_id => tests.id('pkgV'))$$, 'PT404', null, 'center B: cannot use a package of A');

select tests.as_postgres();
select ok(not has_table_privilege('authenticated', 'public.' || t, 'INSERT,UPDATE,DELETE,TRUNCATE')
      and not has_any_column_privilege('authenticated', 'public.' || t, 'INSERT,UPDATE'), 'no direct writes: ' || t) from money_tables;
select ok(not has_table_privilege('service_role', 'public.' || t, 'UPDATE,DELETE,TRUNCATE'), 'service role cannot rewrite: ' || t)
from (select t from money_tables union all select unnest(array['audit_log', 'subject_prices', 'package_versions', 'package_subjects',
  'teacher_invitation_terms', 'teacher_agreements', 'guardian_consents'])) x;
select ok(not exists (select 1 from public.audit_log where summary::text ~ '(sibling|waiver|typing|left the)'), 'free-text reasons stay out of the audit log');

select * from finish();
rollback;
