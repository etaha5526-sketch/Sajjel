#!/usr/bin/env bash
# Phones scanning at the same moment, against the local stack only: the same
# students in several sessions, online and in batches after working offline, with
# cash at the door and at the desk, while the sessions are closed, reopened and
# corrected. Checks: one row per student and session, no session used twice or
# lost, no deadlock. Resets the database before and after.
set -euo pipefail
cd "$(dirname "$0")/.."
supabase db reset >/dev/null 2>&1
db() { docker exec -i supabase_db_centers_app psql -U postgres -qAt -v ON_ERROR_STOP=1 "$@"; }
trap 'supabase db reset >/dev/null 2>&1' EXIT

db < tests/database/000_setup.test.sql >/dev/null
db >/dev/null <<'SQL'
select tests.seed_world();
-- The desk takes 10 pounds; somebody else may have taken the rest just before.
create function tests.pay(p_student uuid) returns void language plpgsql as $$
begin
  perform public.collect_payment(id, 1000, 'cash', gen_random_uuid()) from public.subscriptions
  where student_id = p_student and kind = 'session_bundle' and price_piasters >= paid_piasters + 1000 and cancelled_at is null;
exception when sqlstate 'PT422' then null;
end $$;
grant execute on function tests.pay(uuid) to authenticated;
grant insert on tests.fx to authenticated;
update public.centers set absence_consumes_session = true where id = tests.id('A');
begin;
select tests.as_user('ownerA');
insert into tests.fx select 'phys', public.save_subject('Physics');
insert into tests.fx select 'price', public.set_subject_price(tests.id('phys'), 'session_bundle', 20000, 3, 30);
insert into tests.fx select 'one', public.set_subject_price(tests.id('phys'), 'per_session', 5000);
insert into tests.fx select 'S' || n, student_id from generate_series(1, 10) n,
  lateral public.register_student('Student ' || n, p_enrollments => jsonb_build_array(jsonb_build_object('subject_id', tests.id('phys'))));
select public.sell_subscription(tests.id('S' || n), gen_random_uuid(), tests.id('price')) from generate_series(1, 10) n;
insert into tests.fx select 'C' || n, public.create_session(tests.id('phys'), now() - make_interval(secs => n), 60) from generate_series(1, 6) n;
commit;
SQL
docker exec -i supabase_db_centers_app sh -c 'cat > /tmp/scan.sql' <<'SQL'
\set s random(1, 10)
\set c random(1, 6)
\set c2 random(1, 6)
\set s2 random(1, 10)
\set s3 random(1, 10)
\set what random(1, 20)
begin;
select tests.as_user('ownerA');
\if :what = 1
select public.close_session(tests.id('C' || :c));
\elif :what = 2
select public.reopen_session(tests.id('C' || :c));
\elif :what <= 8
select public.sync_attendance(tests.id('A'), jsonb_agg(jsonb_build_object('id', gen_random_uuid(), 'session_id', tests.id('C' || c),
  'student_id', tests.id('S' || s), 'method', 'scan', 'recorded_at', now(), 'cash_piasters', 5000)))
from (values (:c, :s), (:c2, :s2), (:c, :s3)) v (c, s);
\elif :what = 9
select tests.pay(tests.id('S' || :s));
\elif :what <= 12
select public.correct_attendance(tests.id('C' || :c), tests.id('S' || :s), 'excused', 'concurrency');
\else
select public.record_attendance(tests.id('C' || :c), gen_random_uuid(), p_student_id => tests.id('S' || :s), p_let_in => true, p_reason => 'late');
\endif
commit;
SQL
docker exec supabase_db_centers_app pgbench -U postgres -n -c 20 -j 4 -t 100 -f /tmp/scan.sql postgres 2>&1 |
  grep -E "actually processed|latency average|failed|ERROR|aborted"

result=$(db <<'SQL'
select case when
  not exists (select 1 from public.attendance group by session_id, student_id having count(*) > 1)
  -- every subscription used exactly as often as rows point to it
  and not exists (select 1 from public.subscriptions s where s.cancelled_at is null and s.sessions_used <>
                    (select count(*) from public.attendance a where a.subscription_id = s.id))
  and not exists (select 1 from public.attendance a join public.subscriptions s on s.id = a.subscription_id where s.cancelled_at is not null)
  and not exists (select 1 from public.attendance where status = 'present' and subscription_id is null)
  and (select count(*) from public.attendance) = 60
  and not exists (select 1 from public.subscriptions where paid_piasters > price_piasters)
  and (select coalesce(sum(paid_piasters), 0) from public.subscriptions) = (select coalesce(sum(amount_piasters), 0) from public.payments)
  and (select count(*) from public.payments) = (select max(receipt_seq) from public.payments)
  then 'OK ' || (select count(*) from public.attendance_changes) || ' changes' else 'MISMATCH' end;
SQL
)
echo "$result"
[[ "$result" == OK* ]]

# The dashboard jobs, run as cron runs them (they commit, so pgTAP cannot).
# Three old days are marked by hand; every day must then equal its raw rows.
result=$(db <<'SQL'
insert into private.stats_dirty (center_id, business_date)
select tests.id('A'), private.center_today(tests.id('A')) - n from generate_series(8, 10) n;
call private.refresh_dirty_stats();
call private.refresh_all_stats();
select case when not exists (select 1 from private.stats_dirty)
  and (select count(*) from public.center_daily_stats where center_id = tests.id('A')) = 7
  and not exists (
    select 1 from public.center_daily_stats d where d.center_id = tests.id('A') and d.present_count <>
      (select count(*) from public.attendance a join public.class_sessions s on s.id = a.session_id and s.status <> 'cancelled'
       where a.center_id = d.center_id and a.business_date = d.business_date and a.status = 'present'))
  and not exists (select 1 from private.job_problems where job = 'center-stats')
  then 'OK dashboard jobs' else 'MISMATCH in the dashboard rollup' end;
SQL
)
echo "$result"
[[ "$result" == OK* ]]
