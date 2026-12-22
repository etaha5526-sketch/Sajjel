#!/usr/bin/env bash
# Phones scanning at the same moment, against the local stack only: the same
# students in several sessions, while the sessions are closed, reopened and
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
\set what random(1, 20)
begin;
select tests.as_user('ownerA');
\if :what = 1
select public.close_session(tests.id('C' || :c));
\elif :what = 2
select public.reopen_session(tests.id('C' || :c));
\elif :what <= 5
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
  then 'OK ' || (select count(*) from public.attendance_changes) || ' changes' else 'MISMATCH' end;
SQL
)
echo "$result"
[[ "$result" == OK* ]]
