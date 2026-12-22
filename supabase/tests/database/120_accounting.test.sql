-- Teacher accounting (step 13): the figures of "احسبلي", balances, payouts,
-- month close, reconciliation, and who may see what.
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
create function tests.m(p_ago integer) returns date language sql security definer as
  $$ select (date_trunc('month', tests.today()) - make_interval(months => p_ago))::date $$;
create function tests.price(p_subject text, p_model public.price_model) returns uuid language sql security definer as
  $$ select id from public.subject_prices where subject_id = tests.id(p_subject) and model = p_model and valid_to is null $$;
-- A subscription and its payment on an old day, written as the RPCs would.
create function tests.old_sale(p_key text, p_student text, p_subject text, p_kind public.subscription_kind, p_day date, p_price bigint, p_paid bigint)
returns void language plpgsql security definer as $$
declare s public.subscriptions%rowtype; p public.payments%rowtype;
begin
  insert into public.subscriptions (center_id, student_id, kind, subject_id, subject_price_id, package_version_id, list_price_piasters,
                                    starts_on, ends_on, sessions_total, request_id)
  values (tests.id('A'), tests.id(p_student), p_kind, case when p_kind <> 'package' then tests.id(p_subject) end,
          case when p_kind <> 'package' then tests.price(p_subject, p_kind::text::public.price_model) end,
          case when p_kind = 'package' then tests.id('pkgV') end, p_price,
          case when p_kind = 'monthly' then date_trunc('month', p_day)::date else p_day end,
          case p_kind when 'per_session' then p_day else (date_trunc('month', p_day) + interval '1 month')::date - 1 end,
          case p_kind when 'per_session' then 1 when 'session_bundle' then 3 end, gen_random_uuid()) returning * into s;
  insert into tests.fx values (p_key, s.id);
  if p_paid = 0 then return; end if;
  insert into private.counters as c (center_id, name, value) values (s.center_id, 'receipt:' || extract(year from p_day), 1)
  on conflict (center_id, name) do update set value = c.value + 1;
  insert into public.payments (center_id, student_id, subscription_id, kind, amount_piasters, method, business_date, receipt_year, receipt_seq, request_id, collected_by)
  select s.center_id, s.student_id, s.id, 'payment', p_paid, 'cash', p_day, extract(year from p_day), c.value, gen_random_uuid(), tests.id('ownerA')
  from private.counters c where c.center_id = s.center_id and c.name = 'receipt:' || extract(year from p_day) returning * into p;
  insert into public.cashbox_transactions (center_id, business_date, kind, method, amount_piasters, payment_id, created_by)
  values (p.center_id, p_day, 'payment', 'cash', p_paid, p.id, p.collected_by);
  update public.subscriptions set paid_piasters = paid_piasters + p_paid where id = s.id;
  perform private.allocate_payment(p, s);
  insert into tests.fx values (p_key || '.pay', p.id);
end $$;
create function tests.seen(p_subject text, p_student text, p_day date, p_teacher text, p_status public.attendance_status default 'present')
returns void language plpgsql security definer as $$
declare v uuid; v_at timestamptz := (p_day + time '00:10') at time zone 'Africa/Cairo' + make_interval(mins => (select count(*)::int from public.class_sessions));
begin
  insert into public.class_sessions (center_id, subject_id, teacher_user_id, starts_at, ends_at, status)
  values (tests.id('A'), tests.id(p_subject), tests.id(p_teacher), v_at, v_at + interval '1 hour', 'closed') returning id into v;
  insert into public.attendance (center_id, session_id, business_date, subject_id, student_id, status, method, recorded_at)
  values (tests.id('A'), v, p_day, tests.id(p_subject), tests.id(p_student), p_status, 'manual', now());
end $$;
create function tests.calc(p_who text, p_teacher text, p_from date, p_to date) returns jsonb language plpgsql as $$
declare r jsonb;
begin
  perform tests.as_user(p_who);
  r := public.calc_report(tests.id('A'), tests.id(p_teacher), p_from, p_to);
  perform tests.as_postgres();
  return r;
end $$;
create function tests.month_end(p date) returns date language sql as $$ select (p + interval '1 month')::date - 1 $$;
create function tests.pay(p_who text, p_teacher text, p_amount bigint, p_request uuid default gen_random_uuid()) returns text language sql as $$
  select tests.err(p_who, format('select public.pay_teacher(%L, %s, ''cash'', %L)', tests.id(p_teacher), p_amount, p_request)) $$;
create function tests.balance(p_teacher text) returns bigint language sql security definer as
  $$ select balance from private.teacher_balances(tests.id('A'), tests.id(p_teacher)) $$;
grant execute on all functions in schema tests to public;
grant usage on schema tests to public;

-- The center exists since three months ago; two teachers, one leaves later.
update public.centers set created_at = tests.m(3)::timestamptz + interval '12 hours' where id = tests.id('A');
insert into public.center_members (center_id, user_id, role) values (tests.id('A'), tests.id('teacherT2'), 'teacher');
insert into public.staff_permissions (center_id, user_id, permission) values
  (tests.id('A'), tests.id('staffA1'), 'accounting.view'),
  (tests.id('A'), tests.id('staffA2'), 'accounting.view'), (tests.id('A'), tests.id('staffA2'), 'cashbox.manage'),
  (tests.id('A'), tests.id('staffA3'), 'cashbox.manage');
do $$ declare m date; begin -- the past has no partitions in a new database
  for i in 1..3 loop
    m := tests.m(i);
    if to_regclass(format('private.attendance_y%sm%s', to_char(m, 'YYYY'), to_char(m, 'MM'))) is null then
      execute format('create table private.attendance_y%sm%s partition of public.attendance for values from (%L) to (%L)',
        to_char(m, 'YYYY'), to_char(m, 'MM'), m, (m + interval '1 month')::date);
    end if;
  end loop;
end $$;

select tests.as_user('ownerA');
select tests.keep('phys', public.save_subject('Physics', 'G3', tests.id('teacherT')));
select tests.keep('chem', public.save_subject('Chemistry', 'G3', tests.id('teacherT')));
select tests.keep('math', public.save_subject('Math', 'G3', tests.id('teacherT2')));
select public.set_subject_price(tests.id(x), 'monthly', 30000) from unnest(array['phys', 'chem', 'math']) x;
select public.set_subject_price(tests.id(x), 'per_session', 5000) from unnest(array['phys', 'chem', 'math']) x;
select public.set_subject_price(tests.id('phys'), 'session_bundle', 20000, 3, 30);
select tests.keep('pkg', public.save_package('Three', 100000, 30, jsonb_build_array(
  jsonb_build_object('subject_id', tests.id('phys'), 'share_bp', 3334),
  jsonb_build_object('subject_id', tests.id('chem'), 'share_bp', 3333),
  jsonb_build_object('subject_id', tests.id('math'), 'share_bp', 3333))));
select public.set_teacher_agreement(tests.id('teacherT'), 6000);
select public.set_teacher_agreement(tests.id('teacherT2'), 5000);
select tests.keep('S' || n, (select student_id from public.register_student('Student ' || n, p_student_number => 3000 + n))) from generate_series(1, 8) n;
select tests.as_postgres();
select tests.keep('pkgV', (select id from public.package_versions where package_id = tests.id('pkg')));
-- Agreements start today at the earliest, so the past ones are written directly:
-- 60% two months ago, 70% from the middle of last month (a change mid-month).
insert into public.teacher_agreements (center_id, teacher_user_id, version, teacher_share_bp, effective_from, created_by)
select tests.id('A'), tests.id('teacherT'), 100 + n, bp, d, tests.id('ownerA')
from (values (1, 6000, tests.m(3)), (2, 7000, tests.m(1) + 14)) v (n, bp, d);
insert into public.teacher_agreements (center_id, teacher_user_id, version, teacher_share_bp, effective_from, created_by)
values (tests.id('A'), tests.id('teacherT2'), 100, 5000, tests.m(3), tests.id('ownerA'));

-- Last month --------------------------------------------------------------------
select tests.old_sale('o1', 'S1', null, 'package', tests.m(1) + 2, 100000, 100000);      -- T: 33340 + 33330 at 60%
select tests.old_sale('o2', 'S2', 'phys', 'monthly', tests.m(1) + 3, 30000, 30000);      -- T at 60%: 18000
select tests.old_sale('o3', 'S2', 'chem', 'monthly', tests.m(1) + 20, 30000, 20000);     -- T at 70%: 14000, 10000 unpaid
select tests.old_sale('o4', 'S3', 'phys', 'per_session', tests.m(1) + 20, 5000, 0);      -- on credit
select tests.old_sale('o5', 'S3', 'phys', 'per_session', tests.m(1) + 21, 5000, 5000);   -- T at 70%: 3500
select tests.old_sale('o6', 'S4', null, 'package', tests.m(1) + 21, 100000, 99999);      -- one piaster left
select tests.old_sale('o7', 'S5', 'math', 'monthly', tests.m(1) + 5, 30000, 30000);      -- T2: 15000
select tests.old_sale('o0', 'S5', 'phys', 'monthly', tests.m(2) + 5, 30000, 30000);      -- two months ago, T: 18000
select tests.seen('phys', 'S1', tests.m(1) + 4, 'teacherT');
select tests.seen('phys', 'S2', tests.m(1) + 4, 'teacherT');
select tests.seen('chem', 'S2', tests.m(1) + 21, 'teacherT');
select tests.seen('phys', 'S3', tests.m(1) + 21, 'teacherT', 'absent');
select tests.seen('phys', 'S3', tests.m(1) + 21, 'teacherT2'); -- a stand-in taught it
select lives_ok('set constraints all immediate', 'the scenario itself reconciles');
set constraints all deferred;

create temp table live as select tests.calc('ownerA', 'teacherT', tests.m(1), tests.month_end(tests.m(1))) as r;
grant select on live to public;
select is((r -> 'total' ->> 'package_students')::int, 2, 'package students, once each') from live;
select is((r -> 'total' ->> 'subscription_students')::int, 1, 'one student in two subjects is one student') from live;
select is((r -> 'total' ->> 'per_session_students')::int, 1, 'students per session') from live;
select is((r -> 'total' ->> 'present')::int, 3, 'attendance counts who came to HIS sessions') from live;
select is((r ->> 'closed')::boolean, false, 'an open month is live') from live;
select is((r -> 'total' ->> 'collected')::bigint, (66670 + 30000 + 20000 + 5000 + 66669)::bigint, 'collected') from live;
select is((r -> 'total' ->> 'collected')::bigint, (r -> 'total' ->> 'teacher')::bigint + (r -> 'total' ->> 'center')::bigint, 'collected = teacher + center') from live;
select is((r -> 'total' ->> 'teacher')::bigint, (select sum(teacher_piasters)::bigint from public.revenue_allocations
  where teacher_user_id = tests.id('teacherT') and business_date between tests.m(1) and tests.month_end(tests.m(1))), 'dues = the ledger') from live;
select is((r -> 'total' ->> 'teacher')::bigint, (20004 + 19998 + 18000 + 14000 + 3500 + 46668)::bigint, '60% before the change, 70% after') from live;
select is((r -> 'total' ->> 'unpaid')::bigint, (10000 + 5000 + (select case when s.p[1] = 1 or s.p[2] = 1 then 1 else 0 end
  from (select private.split_piasters(1, array_agg(share_bp::bigint order by subject_id = tests.id('math'), subject_id)) p
        from public.package_subjects where package_version_id = tests.id('pkgV')) s))::bigint, 'unpaid, packages by their split') from live;
select is(jsonb_array_length(r -> 'subjects'), 2, 'drill-down per subject') from live;
select is((select sum((s ->> 'teacher')::bigint)::bigint from live, jsonb_array_elements(r -> 'subjects') s),
  (select (r -> 'total' ->> 'teacher')::bigint from live), 'subjects add up to the total');
select is((r ->> 'balance')::bigint, (r -> 'total' ->> 'teacher')::bigint + 18000, 'he is owed both months') from live;
select is(tests.calc('ownerA', 'teacherT', tests.m(1), tests.m(1) + 13) -> 'total' ->> 'teacher', '58002', 'any period can be asked');
select is(tests.calc('ownerA', 'teacherT2', tests.m(1), tests.month_end(tests.m(1))) -> 'total' ->> 'present', '1', 'the stand-in gets the attendance');

-- What the teacher sees -----------------------------------------------------------
select is(tests.calc('teacherT', 'teacherT', tests.m(1), tests.month_end(tests.m(1))) -> 'total' ->> 'teacher', r -> 'total' ->> 'teacher', 'the teacher sees his share') from live;
select ok(not (x -> 'total') ?| array['collected', 'center', 'unpaid', 'pending'], 'but not what was collected or the center''s part')
from tests.calc('teacherT', 'teacherT', tests.m(1), tests.month_end(tests.m(1))) x;
select ok(not (s ?| array['collected', 'center', 'unpaid', 'pending']), 'nor per subject')
from tests.calc('teacherT', 'teacherT', tests.m(1), tests.month_end(tests.m(1))) x, jsonb_array_elements(x -> 'subjects') s;
select ok(not (x -> 'total') ?| array['collected', 'center'], 'nor when there is nothing')
from tests.calc('teacherT', 'teacherT', tests.m(3), tests.month_end(tests.m(3))) x;
select tests.as_user('teacherT');
select is((public.my_dues(tests.m(1)) ->> 'dues'), (select r -> 'total' ->> 'teacher' from live), 'my dues of the month');
select is(jsonb_array_length(public.my_dues(tests.m(1)) -> 'centers'), 2, '... over all his centers');
select is((public.my_dues() ->> 'balance')::bigint, (select (r ->> 'balance')::bigint from live), '... and in total');
select is((select count(*)::int from public.revenue_allocations) + (select count(*)::int from public.teacher_monthly_stats)
  + (select count(*)::int from public.cashbox_transactions), 0, 'no raw money rows for him');
select tests.as_postgres();

-- Who may do what -------------------------------------------------------------------
create temp table who (n int, w text, calc text, month text, mine text, pay text, undo text, list text, close text);
insert into who values
  (1, 'anon', '42501', '42501', '42501', '42501', '42501', '42501', '42501'),
  (2, 'ownerA', 'ok', 'ok', 'PT403', 'PT422', 'PT404', 'ok', 'PT409'),
  (3, 'staffA1', 'ok', 'ok', 'PT403', 'PT403', 'PT403', 'ok', 'PT403'),  -- accounting only
  (4, 'staffA2', 'ok', 'ok', 'PT403', 'PT422', 'PT403', 'ok', 'PT403'),  -- accounting and cashbox
  (5, 'staffA3', 'PT403', 'PT403', 'PT403', 'PT403', 'PT403', 'PT403', 'PT403'), -- cashbox only
  (6, 'teacherT', 'ok', 'PT403', 'ok', 'PT403', 'PT403', 'ok', 'PT403'),
  (7, 'teacherT2', 'PT403', 'PT403', 'ok', 'PT403', 'PT403', 'PT403', 'PT403'),
  (8, 'studentSA', 'PT403', 'PT403', 'PT403', 'PT403', 'PT403', 'PT403', 'PT403'),
  (9, 'ownerB', 'PT403', 'ok', 'PT403', 'PT422', 'PT404', 'PT403', 'PT409'),
  (10, 'admin', 'PT403', 'PT403', 'PT403', 'PT403', 'PT403', 'PT403', 'PT403');
select is(tests.err(w, $$select public.calc_report(tests.id('A'), tests.id('teacherT'), tests.today(), tests.today())$$), calc, 'calc_report: ' || w) from who order by n;
select is(tests.err(w, 'select public.accounting_month()'), month, 'accounting_month: ' || w) from who order by n;
select is(tests.err(w, 'select public.my_dues()'), mine, 'my_dues: ' || w) from who order by n;
select is(tests.err(w, $$select public.pay_teacher(tests.id('teacherT'), 0, 'cash', gen_random_uuid())$$), pay, 'pay_teacher: ' || w) from who order by n;
select is(tests.err(w, $$select public.undo_teacher_payout(1, 'a reason')$$), undo, 'undo_teacher_payout: ' || w) from who order by n;
select is(tests.err(w, $$select * from public.teacher_payouts(tests.id('A'), tests.id('teacherT'))$$), list, 'teacher_payouts: ' || w) from who order by n;
select is(tests.err(w, 'select public.close_month(tests.m(0))'), "close", 'close_month (not ended): ' || w) from who order by n;
select is(tests.err('ownerB', $$select public.pay_teacher(tests.id('teacherT2'), 5, 'cash', gen_random_uuid())$$), 'PT404', 'a teacher of another center');
select is(tests.err('ownerA', format($$select public.calc_report(tests.id('A'), tests.id('teacherT'), %s)$$, x)), 'PT422', 'bad period: ' || x)
from unnest(array['null, null', 'current_date, current_date - 1', 'current_date, current_date + 400']) x;

-- The center's month ----------------------------------------------------------------
select tests.as_user('staffA1');
create temp table cm as select public.accounting_month(tests.m(1)) as r;
select is((r ->> 'collected')::bigint, (100000 + 30000 + 20000 + 5000 + 99999 + 30000)::bigint, 'the whole center') from cm;
select is((r ->> 'collected')::bigint, (r ->> 'teachers_share')::bigint + (r ->> 'center_share')::bigint + (r ->> 'pending')::bigint, 'and it adds up') from cm;
select is((r ->> 'to_close')::date, tests.m(3), 'the oldest month to close') from cm;
select is(jsonb_array_length(r -> 'teachers'), 2, 'both teachers') from cm;
select tests.as_postgres();

-- Payouts ---------------------------------------------------------------------------
select tests.keep('q1', gen_random_uuid());
select is(tests.pay('staffA2', 'teacherT', 20000, tests.id('q1')), 'ok', 'staff with both permissions pay');
select is(tests.pay('staffA2', 'teacherT', 20000, tests.id('q1')), 'ok', 'a retry is fine');
select is(tests.pay('staffA2', 'teacherT', 20001, tests.id('q1')), 'PT409', 'the same request with another amount is not');
select is(tests.pay('staffA2', 'teacherT2', 20000, tests.id('q1')), 'PT409', '... or another teacher');
select is((select count(*)::int from public.cashbox_transactions where kind = 'teacher_payout'), 1, 'paid once');
select is(tests.balance('teacherT'), (select (r ->> 'balance')::bigint - 20000 from live), 'the balance goes down');
select is(tests.pay('ownerA', 'teacherT', tests.balance('teacherT') + 1), 'PT409', 'never more than he is owed');
select is(tests.pay('ownerA', 'teacherT', tests.balance('teacherT')), 'ok', 'exactly what he is owed');
select is(tests.balance('teacherT'), 0::bigint, 'settled');
select is(tests.pay('ownerA', 'teacherT', 1), 'PT409', 'nothing left to pay');
select is((select sum(amount_piasters)::bigint from public.cashbox_transactions where kind = 'teacher_payout'), (select -(r ->> 'balance')::bigint from live), 'an expense of the cashbox');
select tests.as_user('teacherT');
select results_eq($$select amount_piasters, paid_by, undone_reason from public.teacher_payouts(tests.id('A'), tests.id('teacherT')) offset 1$$,
  $$values (20000::bigint, null::text, null::text)$$, 'he sees what he took, not who paid');
select tests.as_user('staffA1');
select is((select paid_by from public.teacher_payouts(tests.id('A'), tests.id('teacherT')) offset 1), 'Staff A2', 'the accounting shows who paid');
select tests.as_postgres();
create temp table po as select min(id) id from public.cashbox_transactions where kind = 'teacher_payout'; grant select on po to public;
select is(tests.err('ownerA', 'select public.undo_teacher_payout((select id from po), '' '')'), 'PT422', 'an undo needs a reason');
select is(tests.err('ownerA', 'select public.undo_teacher_payout((select id from po), ''not given'')'), 'ok', 'the owner undoes');
select is(tests.err('ownerA', 'select public.undo_teacher_payout((select id from po), ''not given'')'), 'PT409', 'once');
select is(tests.err('ownerA', 'select public.undo_teacher_payout((select max(id) from public.cashbox_transactions where reverses_id is not null), ''not given'')'), 'PT404', 'an undo cannot be undone');
select is(tests.balance('teacherT'), 20000::bigint, 'he is owed it again');
select tests.as_user('ownerA');
select is((select array_agg(undone_reason) from public.teacher_payouts(tests.id('A'), tests.id('teacherT'))), array[null, 'not given'], 'the history keeps both');
select is((public.accounting_month() ->> 'paid_out')::bigint, (select (r ->> 'balance')::bigint - 20000 from live), 'this month''s payouts');
select tests.as_postgres();
select is((select count(*)::int from public.audit_log where action in ('teacher.payout', 'teacher.payout_undo')), 3, 'audited');

-- Refund after the payout: the next dues shrink -----------------------------------------
select is(tests.err('ownerA', $$select * from public.refund_payment(tests.id('o2.pay'), 'moved away', gen_random_uuid())$$), 'ok', 'refund');
select is(tests.balance('teacherT'), 2000::bigint, 'his part comes back from what he is owed');
select is(tests.err('ownerA', $$select * from public.refund_payment(tests.id('o3.pay'), 'moved away', gen_random_uuid())$$), 'ok', 'another');
select is(tests.balance('teacherT'), -12000::bigint, 'he may owe the center');
select is(tests.pay('ownerA', 'teacherT', 1), 'PT409', 'then nothing is paid');
select is(tests.calc('ownerA', 'teacherT', tests.m(1), tests.month_end(tests.m(1))) -> 'total' ->> 'teacher', r -> 'total' ->> 'teacher', 'last month''s dues do not change') from live;

-- Close -------------------------------------------------------------------------------------
create temp table before as
  select t, m, tests.calc('ownerA', t, tests.m(m), tests.month_end(tests.m(m))) as r, tests.balance(t) as b
  from unnest(array['teacherT', 'teacherT2']) t, generate_series(1, 3) m;
select is(tests.err('ownerA', 'select public.close_month(tests.m(1) + 1)'), 'PT422', 'a month starts on the first');
select throws_ok($$insert into public.monthly_closings (center_id, month) values (tests.id('A'), tests.m(0))$$, 'PT409', null, 'this month cannot close');
select tests.as_user('ownerA');
select is(public.close_month(tests.m(2)), 2, 'closing takes the older months too');
select is((public.accounting_month() ->> 'to_close')::date, tests.m(1), 'one is left');
select is(public.close_month(tests.m(1)), 1, 'then the last one');
select is(public.close_month(tests.m(1)), 0, 'again changes nothing');
select ok((public.accounting_month(tests.m(1)) ->> 'closed')::boolean, 'shown as closed');
select is(public.accounting_month() -> 'to_close', 'null'::jsonb, 'nothing left to close');
select tests.as_postgres();
select is(tests.calc('ownerA', t, tests.m(m), tests.month_end(tests.m(m))) - 'closed', r - 'closed', format('%s, %s months ago: frozen = live', t, m)) from before order by t, m;
select ok(bool_and((tests.calc('ownerA', t, tests.m(m), tests.month_end(tests.m(m))) ->> 'closed')::boolean), 'and read as closed') from before;
select ok(not (x -> 'total') ?| array['collected', 'center', 'unpaid', 'pending'] and x -> 'total' ->> 'teacher' = r -> 'total' ->> 'teacher', 'the teacher''s frozen month hides the same')
from live, tests.calc('teacherT', 'teacherT', tests.m(1), tests.month_end(tests.m(1))) x;
select is(tests.balance(t), max(b), 'the balance of ' || t || ' survives the close') from before group by t;
select tests.as_postgres();
select is(tests.err('ownerA', $$select * from public.void_payment(tests.id('o5.pay'), 'by mistake', gen_random_uuid())$$), 'ok', 'an old payment can still be voided');
select is(tests.calc('ownerA', 'teacherT', tests.m(1), tests.month_end(tests.m(1))) -> 'total', r -> 'total', 'a later void does not touch a closed month') from before where t = 'teacherT' and m = 1;
select is(tests.balance('teacherT'), -15500::bigint, 'it lands in the open one');
select is_empty($$select * from private.reconcile(tests.id('A'), '-infinity')$$, 'everything reconciles');
select is((select count(*)::int from public.audit_log where action = 'month.close'), 3, 'three closes in the audit log');

-- A teacher who left still sees and gets his dues ----------------------------------------------
select tests.as_user('ownerA');
select public.save_subject('Math', 'G3', null, tests.id('math'));
select public.remove_teacher(tests.id('teacherT2'));
select ok((select (t ->> 'left')::boolean from jsonb_array_elements(public.accounting_month() -> 'teachers') t where t ->> 'id' = tests.id('teacherT2')::text), 'listed as gone while he is owed');
select tests.as_postgres();
select is(tests.err('teacherT2', $$select public.calc_report(tests.id('A'), tests.id('teacherT2'), tests.m(1), tests.month_end(tests.m(1)))$$), 'ok', 'his report stays open to him');
select tests.as_user('teacherT2');
select is((public.my_dues() ->> 'balance')::bigint, (select balance from (select tests.balance('teacherT2') balance) x), 'and his balance');
select tests.as_postgres();
select is(tests.pay('ownerA', 'teacherT2', tests.balance('teacherT2')), 'ok', 'and he can be paid');
select tests.as_user('ownerA');
select is(jsonb_array_length(public.accounting_month() -> 'teachers'), 1, 'then he is no longer listed');
select tests.as_postgres();

-- By itself on the 5th ----------------------------------------------------------------------------
select is(private.close_due_months(tests.id('B')), 0, 'a new center has nothing to close');
update public.centers set created_at = tests.m(2)::timestamptz + interval '12 hours' where id = tests.id('B');
select is(private.close_due_months(tests.id('B')), case when extract(day from tests.today()) >= 5 then 2 else 1 end, 'finished months close by themselves');
select ok((select bool_and(closed_by is null) from public.monthly_closings where center_id = tests.id('B')), 'with nobody''s name');
select is_empty('select * from private.job_problems', 'and without problems');
select is((select count(*)::int from cron.job where jobname in ('close-months', 'reconcile-money')), 2, 'both jobs are scheduled');
-- The check does find a difference.
alter table public.teacher_monthly_stats disable trigger teacher_monthly_stats_frozen;
update public.teacher_monthly_stats set teacher_piasters = teacher_piasters + 1, center_piasters = center_piasters - 1
where center_id = tests.id('A') and month = tests.m(1) and teacher_user_id = tests.id('teacherT');
alter table public.teacher_monthly_stats enable trigger teacher_monthly_stats_frozen;
select is((select count(*)::int from private.reconcile(tests.id('A'), '-infinity')), 1, 'a wrong figure is found');
select * from finish();
rollback;
