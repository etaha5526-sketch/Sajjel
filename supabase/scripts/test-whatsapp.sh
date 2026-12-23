#!/usr/bin/env bash
# Weekly reports end to end against the LOCAL stack and a stand-in for Meta:
# queueing, parallel workers, one of them killed, refusals, lost answers,
# delivery notices and a "stop". Fails unless every message arrived exactly
# once and only at guardians who agreed. RESETS the database.
# Usage: supabase/scripts/test-whatsapp.sh [centers=10] [students per center=200]
set -euo pipefail
cd "$(dirname "$0")/.."
centers="${1:-10}"; students="${2:-200}"
supabase db reset >/dev/null 2>&1
eval "$(supabase status -o env 2>/dev/null | grep -E '^(API_URL|SECRET_KEY)=')"
db() { docker exec -i supabase_db_centers_app psql -U postgres -d postgres -qAtX -v ON_ERROR_STOP=1 "$@"; }
pids=()
trap 'kill "${pids[@]}" 2>/dev/null || true' EXIT

db -v centers="$centers" -v students="$students" <<'SQL'
-- This job would call a worker of its own.
select cron.unschedule('whatsapp-worker') is null, cron.unschedule('guardian-messages') is null \g /dev/null
insert into public.centers (code, name) select 'cent' || n, 'سنتر ' || n from generate_series(1, :centers) n;
insert into public.subjects (center_id, name) select id, 'فيزياء' from public.centers;
insert into public.students (center_id, student_number, full_name) select c.id, 1000 + n, 'طالب ' || n from public.centers c, generate_series(1, :students) n;
insert into public.guardian_contacts (center_id, student_id, full_name, phone, is_primary)
  select center_id, id, 'ولي أمر', '01' || lpad((row_number() over (order by id))::text, 9, '0'), true from public.students;
-- 9 of 10 agreed; the others said no or were never asked.
insert into public.guardian_consents (center_id, guardian_contact_id, channel, granted, method, phone)
  select center_id, id, 'whatsapp', right(phone, 1) <> '7', 'paper', phone from public.guardian_contacts where right(phone, 2) <> '07';
insert into public.class_sessions (center_id, subject_id, starts_at, ends_at, status)
  select s.center_id, s.id, now() - make_interval(days => n), now() - make_interval(days => n) + interval '1 hour', 'closed' from public.subjects s, generate_series(2, 4) n;
insert into public.attendance (center_id, session_id, business_date, subject_id, student_id, status, method, recorded_at)
  select s.center_id, s.id, s.business_date, s.subject_id, t.id, (case when t.student_number % 5 = 0 then 'absent' else 'present' end)::public.attendance_status, 'manual', now()
  from public.class_sessions s join public.students t on t.center_id = s.center_id;
insert into public.platform_plans (name) values ('test');
insert into public.platform_plan_versions (plan_id, whatsapp_piasters) select id, 75 from public.platform_plans;
insert into public.center_plans (center_id, plan_id) select c.id, p.id from public.centers c, public.platform_plans p;
update public.message_templates set approved_at = now();
alter table public.feature_flags disable trigger user;
insert into public.feature_flags (center_id, key, enabled) select id, 'whatsapp', true from public.centers;
update public.feature_flags set enabled = true, updated_at = now() - interval '9 days' where key = 'whatsapp';
alter table public.feature_flags enable trigger user;
update public.centers set guardian_report_weekday = extract(dow from (now() - interval '1 hour') at time zone timezone),
  guardian_report_time = date_trunc('minute', (now() - interval '1 hour') at time zone timezone)::time;
analyze;
\timing on
call private.queue_guardian_messages();
call private.queue_guardian_messages();
\timing off
-- Whatever the hour of this test is.
update public.notification_outbox set next_attempt_at = now();
insert into private.center_send_rate (center_id) select id from public.centers;
SQL
expected=$(db -c "select count(*) from public.guardian_contacts where right(phone, 1) <> '7'")
key=$(db -c "select decrypted_secret from vault.decrypted_secrets where name = 'worker_key'")

deno run --allow-net scripts/fake-whatsapp.ts 8787 2>/dev/null & pids+=($!)
export SUPABASE_URL="$API_URL" SUPABASE_SECRET_KEY="$SECRET_KEY" WHATSAPP_TOKEN=test WHATSAPP_PHONE_NUMBER_ID=1 \
  WHATSAPP_API_URL=http://127.0.0.1:8787 WHATSAPP_APP_SECRET=test-app-secret WHATSAPP_VERIFY_TOKEN=test-verify
cd functions
for f in whatsapp-worker whatsapp-webhook; do deno check -q "$f/index.ts"; done
PORT=8801 deno run --allow-env --allow-net --allow-read ../scripts/serve.ts whatsapp-worker & w1=$!; pids+=($w1)
PORT=8802 deno run --allow-env --allow-net --allow-read ../scripts/serve.ts whatsapp-worker & pids+=($!)
PORT=8803 deno run --allow-env --allow-net --allow-read ../scripts/serve.ts whatsapp-webhook & pids+=($!)
for p in 8787/stats 8801 8802 8803; do for _ in $(seq 60); do curl -s -o /dev/null "http://127.0.0.1:$p" && break; sleep 0.5; done; done
cd ..
work() { curl -s -m 60 -X POST -H "x-worker-key: $key" "http://127.0.0.1:$1" -o /dev/null || true; }

start=$(date +%s)
work 8801 & a=$!
work 8802 &
# One worker dies in the middle of a batch.
until [ "$(db -c "select count(*) from public.notification_outbox where status = 'sent'")" -gt $((expected / 10)) ]; do sleep 0.2; done
kill -9 "$w1"; wait "$a" || true
for _ in $(seq 120); do
  # Asked to come back later: now is later.
  db -c "update public.notification_outbox set next_attempt_at = now() where status = 'pending'"
  [ "$(db -c "select count(*) from public.notification_outbox where status = 'pending'")" = 0 ] && break
  work 8802; sleep 1
done
wait %2 2>/dev/null || true
echo "sent in $(($(date +%s) - start)) s: $(curl -s http://127.0.0.1:8787/stats)"

# Meta's side of the story: all of it was delivered, also what nobody confirmed.
hook() { # body, signature secret
  printf '%s' "$1" > "$tmp"
  curl -s -o /dev/null -w '%{http_code}' -X POST -H 'content-type: application/json' \
    -H "x-hub-signature-256: sha256=$(openssl dgst -sha256 -hmac "$2" -r "$tmp" | cut -d' ' -f1)" --data-binary "@$tmp" http://127.0.0.1:8803
}
tmp=$(mktemp)
notices=$(db -c "select jsonb_build_object('entry', jsonb_build_array(jsonb_build_object('changes', jsonb_build_array(jsonb_build_object('value',
  jsonb_build_object('metadata', jsonb_build_object('phone_number_id', '1'), 'statuses', jsonb_agg(jsonb_build_object('id', 'wamid.' || id, 'status', 'delivered', 'biz_opaque_callback_data', id)),
  'messages', jsonb_build_array(jsonb_build_object('from', '201000000001', 'text', jsonb_build_object('body', 'إيقاف')))))))))
  from (select id from public.notification_outbox where status = 'sending' union all (select id from public.notification_outbox where status = 'sent' limit 1000)) x")
unconfirmed=$(db -c "select count(*) from public.notification_outbox where status = 'sending'")
[ "$(hook "$notices" wrong)" = 401 ] || { echo "a forged notice was accepted"; exit 1; }
[ "$(hook "$notices" test-app-secret)" = 200 ] || { echo "a signed notice was refused"; exit 1; }
[ "$(curl -s "http://127.0.0.1:8803/?hub.mode=subscribe&hub.verify_token=test-verify&hub.challenge=42")" = 42 ] || { echo "the address was not confirmed"; exit 1; }
[ "$(curl -s "http://127.0.0.1:8803/?hub.mode=subscribe&hub.verify_token=x&hub.challenge=42")" = "" ] || { echo "a wrong token was accepted"; exit 1; }
rm -f "$tmp"

stats=$(curl -s http://127.0.0.1:8787/stats)
result=$(db -v expected="$expected" <<'SQL'
select case when count(*) = :expected and count(*) filter (where status in ('sent', 'delivered')) = :expected
  and count(distinct guardian_contact_id) = :expected
  and sum(cost_piasters) = 75 * :expected and (select not private.has_guardian_consent(id, 'whatsapp') from public.guardian_contacts where phone = '01000000001')
  then 'OK ' || count(*)::text || ' reports, ' || sum(cost_piasters)::text || ' piasters' else 'MISMATCH ' || (select jsonb_object_agg(status, n)::text from (select status, count(*) as n from public.notification_outbox group by 1) x) end
from public.notification_outbox;
SQL
)
echo "$result, $unconfirmed cleared up by a delivery notice"
# What the killed worker held (two batches at most) may not have left at all;
# it waits for a person as "unknown result" and is never sent by itself.
arrived=$(sed 's/.*"messages":\([0-9]*\).*/\1/' <<<"$stats")
[[ "$result" == OK* ]] && [ "$arrived" -le "$expected" ] && [ "$arrived" -ge $((expected - 100)) ] \
  && [[ "$stats" == *'"repeated":0'* ]] && [[ "$stats" == *'"overlong":0'* ]]
