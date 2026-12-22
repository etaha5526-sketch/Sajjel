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
  and (select sum(amount_piasters) from public.payments) = (select sum(amount_piasters) from public.cashbox_transactions)
  then 'OK ' || (select count(*) || ' payments, ' || sum(amount_piasters) || ' piasters' from public.payments) else 'MISMATCH' end;
SQL
)
echo "$result"
[[ "$result" == OK* ]]
