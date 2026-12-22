#!/usr/bin/env bash
# Many staff collecting, refunding and retrying at the same moment, against the
# local stack only. Checks: no over-payment, no gap in receipt numbers, ledgers
# equal. Resets the database before and after.
set -euo pipefail
cd "$(dirname "$0")/.."
supabase db reset >/dev/null 2>&1
db() { docker exec -i supabase_db_centers_app psql -U postgres -qAt -v ON_ERROR_STOP=1 "$@"; }
trap 'supabase db reset >/dev/null 2>&1' EXIT

db < tests/database/000_setup.test.sql >/dev/null
db >/dev/null <<'SQL'
select tests.seed_world();
begin;
select tests.as_user('ownerA');
with s as (select public.save_subject('Physics', null, tests.id('teacherT')) as id)
select set_config('t.s', id::text, true) from s;
select set_config('t.p', public.set_subject_price(current_setting('t.s')::uuid, 'monthly', 100000)::text, true);
select public.set_teacher_agreement(tests.id('teacherT'), 6000);
select set_config('t.sub', (select subscription_id from public.sell_subscription(tests.id('SA'), gen_random_uuid(), current_setting('t.p')::uuid))::text, true);
select tests.as_postgres();
insert into tests.fx values ('sub', current_setting('t.sub')::uuid);
commit;
SQL

docker exec -i supabase_db_centers_app sh -c 'cat > /tmp/collect.sql' <<'SQL'
\set amount random(1, 900)
begin;
select tests.as_user('ownerA');
select * from public.collect_payment(tests.id('sub'), :amount, 'cash', gen_random_uuid());
commit;
SQL
# One request id shared by every client: must collect exactly once.
docker exec -i supabase_db_centers_app sh -c 'cat > /tmp/retry.sql' <<'SQL'
begin;
select tests.as_user('ownerA');
select * from public.collect_payment(tests.id('sub'), 777, 'cash', '00000000-0000-4000-8000-000000000001');
commit;
SQL
bench() { docker exec supabase_db_centers_app pgbench -U postgres -n -c 20 -j 4 "$@" postgres 2>&1; }
bench -t 5 -f /tmp/retry.sql | grep -E "actually processed|failed"
bench -t 10 -f /tmp/collect.sql | grep -E "actually processed|latency average|failed"
# 200 x ~450 is about 90,000 of 100,000; keep going until over-payment is refused.
# pgbench exits non-zero here on purpose: every client ends on that refusal.
stopped=$( { bench -t 20 -f /tmp/collect.sql || true; } | grep -c "amount is more than what is due" || true)
echo "clients stopped by the over-payment check: $stopped"
[[ "$stopped" -gt 0 ]]

result=$(db <<'SQL'
select case when
  (select count(*) from public.payments where request_id = '00000000-0000-4000-8000-000000000001') = 1
  and (select max(receipt_seq) = count(*) from public.payments)
  and (select paid_piasters <= price_piasters from public.subscriptions)
  and (select sum(amount_piasters) from public.payments) = (select paid_piasters from public.subscriptions)
  and (select sum(amount_piasters) from public.payments) = (select sum(gross_piasters) from public.revenue_allocations)
  and (select sum(amount_piasters) from public.payments) = (select sum(amount_piasters) from public.cashbox_transactions where kind = 'payment')
  then 'OK ' || (select count(*) || ' payments, ' || sum(amount_piasters) || ' piasters' from public.payments) else 'MISMATCH' end;
SQL
)
echo "$result"
[[ "$result" == OK* ]]

# Two staff paying the same teacher at once can never pay more than his dues.
docker exec -i supabase_db_centers_app sh -c 'cat > /tmp/payout.sql' <<'SQL'
\set amount random(1000, 3000)
begin;
select tests.as_user('ownerA');
select public.pay_teacher(tests.id('teacherT'), :amount, 'cash', gen_random_uuid());
commit;
SQL
stopped=$( { bench -t 20 -f /tmp/payout.sql || true; } | grep -c "more than what he is owed" || true)
echo "clients stopped by the balance check: $stopped"
[[ "$stopped" -gt 0 ]]
# The nightly jobs, twice at once.
db -c "update public.centers set created_at = now() - interval '70 days'"
db -c 'call private.close_all_due_months()' & db -c 'call private.close_all_due_months()' && wait $!
db -c 'call private.reconcile_all()'
result=$(db <<'SQL'
select case when
  (select balance from private.teacher_balances(tests.id('A'), tests.id('teacherT'))) between 0 and 2999
  and (select count(*) from public.monthly_closings) >= 2 and not exists (select 1 from private.job_problems)
  and not exists (select 1 from public.centers c cross join lateral private.reconcile(c.id, '-infinity'))
  then 'OK ' || (select count(*) || ' payouts, left ' || (select balance from private.teacher_balances(tests.id('A'), tests.id('teacherT'))) from public.cashbox_transactions where kind = 'teacher_payout')
       || ', ' || (select count(*) from public.monthly_closings) || ' months closed' else 'MISMATCH' end;
SQL
)
echo "$result"
[[ "$result" == OK* ]]

# The desk sells bundles and collects everything owed while the same students are
# let in on credit at the door. No deadlock, no session counted twice or lost.
db >/dev/null <<'SQL'
grant insert on tests.fx to authenticated;
begin;
select tests.as_user('ownerA');
insert into tests.fx select 'chem', public.save_subject('Chemistry');
insert into tests.fx select 'one', public.set_subject_price(tests.id('chem'), 'per_session', 5000);
insert into tests.fx select 'bundle', public.set_subject_price(tests.id('chem'), 'session_bundle', 20000, 4, 30);
insert into tests.fx select 'st' || n, (select student_id from public.register_student('Student ' || n,
  p_enrollments => jsonb_build_array(jsonb_build_object('subject_id', tests.id('chem'))))) from generate_series(1, 5) n;
insert into tests.fx select 'se' || n, public.create_session(tests.id('chem'), date_trunc('day', now(), 'Africa/Cairo') + make_interval(mins => n), 60) from generate_series(1, 60) n;
commit;
create function tests.quiet(p_sql text) returns void language plpgsql as $$
begin execute p_sql; exception when sqlstate 'PT422' or sqlstate 'PT409' then null; end $$;
grant execute on function tests.quiet(text) to authenticated;
SQL
docker exec -i supabase_db_centers_app sh -c 'cat > /tmp/door.sql' <<'SQL'
\set s random(1, 5)
\set e random(1, 60)
begin;
select tests.as_user('ownerA');
select public.record_attendance(tests.id('se' || :e), gen_random_uuid(), p_student_id => tests.id('st' || :s), p_method => 'manual', p_let_in => true);
commit;
SQL
docker exec -i supabase_db_centers_app sh -c 'cat > /tmp/desk.sql' <<'SQL'
\set s random(1, 5)
begin;
select tests.as_user('ownerA');
select tests.quiet(format('select * from public.sell_subscription(%L, gen_random_uuid(), %L, p_pay_piasters => 1000)', tests.id('st' || :s), tests.id('bundle')));
commit;
SQL
docker exec -i supabase_db_centers_app sh -c 'cat > /tmp/dues.sql' <<'SQL'
\set s random(1, 5)
begin;
select tests.as_user('ownerA');
select tests.quiet(format('select * from public.collect_dues(%L, 3000, ''cash'', gen_random_uuid())', tests.id('st' || :s)));
commit;
SQL
bench -t 60 -f /tmp/door.sql@6 -f /tmp/desk.sql@1 -f /tmp/dues.sql@3 | tee /tmp/mix.txt | grep -E "actually processed|latency average|failed" | head -3
grep -q "failed transactions: 0 " /tmp/mix.txt # a deadlock counts as failed
result=$(db <<'SQL'
with x as (select u.*, (select count(*) from public.attendance a where a.subscription_id = u.id and a.status = 'present') as attended
           from public.subscriptions u where u.subject_id = tests.id('chem'))
select case when
  not exists (select 1 from x where cancelled_at is null and sessions_used <> attended)
  and not exists (select 1 from x where cancelled_at is not null and (attended > 0 or paid_piasters > 0))
  and exists (select 1 from x where cancelled_at is not null)
  and (select max(receipt_seq) = count(*) from public.payments)
  and (select sum(amount_piasters) from public.payments) = (select sum(paid_piasters) from public.subscriptions)
  and (select sum(amount_piasters) from public.payments) = (select sum(gross_piasters) from public.revenue_allocations)
  then 'OK ' || (select count(*) filter (where cancelled_at is not null) || ' sessions covered later, ' || count(*) filter (where kind = 'session_bundle') || ' bundles' from x)
  else 'MISMATCH' end;
SQL
)
echo "$result"
[[ "$result" == OK* ]]

# Closing the day while money comes in: every pound is either in the closed day
# or waits for the next one, and the counted cash is the real one.
docker exec -i supabase_db_centers_app sh -c 'cat > /tmp/spend.sql' <<'SQL'
\set amount random(1, 500)
begin;
select tests.as_user('ownerA');
select tests.quiet(format('select public.save_cash_entry(gen_random_uuid(), ''income'', %s, ''cash'', ''Books'')', :amount));
commit;
SQL
docker exec -i supabase_db_centers_app sh -c 'cat > /tmp/closing.sql' <<'SQL'
begin;
select tests.as_user('ownerA');
select tests.count_and_close();
commit;
SQL
# Like a person: when the figures changed meanwhile, look and count again.
db >/dev/null <<'SQL'
create function tests.count_and_close() returns void language plpgsql as $$
declare v_day date := (public.cash_today() ->> 'today')::date; v_cash bigint;
begin
  for i in 1..200 loop
    begin
      v_cash := (public.cash_close_preview(v_day) ->> 'expected')::bigint;
      perform public.close_cash_day(v_day, v_cash, v_cash);
      return;
    exception when sqlstate 'PT409' then
      if public.cash_today() ->> 'closed_on' = v_day::text then return; end if;
    end;
  end loop;
end $$;
grant execute on function tests.count_and_close() to authenticated;
SQL
bench -t 30 -f /tmp/spend.sql@9 -f /tmp/closing.sql@1 | tee /tmp/mix.txt | grep -E "actually processed|failed" | head -2
grep -q "failed transactions: 0 " /tmp/mix.txt
result=$(db <<'SQL'
select case when (select count(*) from public.cashbox_days) = 1
  and not exists (select 1 from private.reconcile_cash(tests.id('A'), '-infinity'))
  then 'OK closed once, ' || (select count(*) from public.cashbox_transactions t join public.cashbox_days d on t.business_date > d.business_date) || ' entries wait for tomorrow'
  else 'MISMATCH' end;
SQL
)
echo "$result"
[[ "$result" == OK* ]]
