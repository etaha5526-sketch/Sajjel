#!/usr/bin/env bash
# Runs attendance.js against the LOCAL stack. First: supabase/perf/generate.sh
# (the sessions belong to the day it runs). Tokens are signed with the local
# test secret for synthetic staff; nothing here works on a hosted project.
# Usage: loadtest/attendance.sh [scans per second] [seconds]
set -euo pipefail
cd "$(dirname "$0")"
K6=grafana/k6@sha256:3d8e5c7f1d53ec59408c2ffbd9943602a0985ffcbd4a2430ec00f3ffca89796e
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
chmod 755 "$dir"
status=$(cd ../supabase && supabase status -o json 2>/dev/null)
get() { python3 -c 'import json, sys; print(json.loads(sys.argv[1])[sys.argv[2]])' "$status" "$1"; }
db() { docker exec -i supabase_db_centers_app psql -U postgres -qAtX -v ON_ERROR_STOP=1 "$@"; }

db >/dev/null <<'SQL'
-- Start from no scans today, so that every scan is a new row.
set session_replication_role = replica;
delete from public.attendance a using public.class_sessions s
where s.id = a.session_id and a.business_date = s.business_date and s.business_date = private.center_today(s.center_id);
SQL
db > "$dir/raw.json" <<'SQL'
with today as (
  select s.id, s.center_id, s.subject_id, dense_rank() over (order by s.center_id) as n
  from public.class_sessions s
  where s.business_date = private.center_today(s.center_id) and s.status = 'scheduled' and s.starts_at < now() + interval '1 day'
    and s.center_id in (select id from public.centers order by id limit 240))
select coalesce(json_agg(x), '[]') from (
  select t.id as session, t.n % 6 = 0 as offline, t.center_id as center,
         (select m.user_id from public.staff_permissions m where m.center_id = t.center_id and m.permission = 'attendance.record' order by m.user_id limit 1) as staff,
         (select json_agg(e.student_id) from (select e.student_id from public.enrollments e where e.center_id = t.center_id
            and e.subject_id = t.subject_id and e.ended_at is null order by e.student_id limit 400) e) as students
  from today t order by t.id) x where x.staff is not null and json_array_length(x.students) > 5;
SQL
JWT_SECRET=$(get JWT_SECRET) python3 - "$dir" $((${1:-300} * ${2:-40})) <<'PY'
import base64, hashlib, hmac, json, os, sys, time
def b64(b): return base64.urlsafe_b64encode(b).rstrip(b"=").decode()
def token(sub):
    now = int(time.time())
    body = ".".join(b64(json.dumps(p).encode()) for p in (
        {"alg": "HS256", "typ": "JWT"},
        {"sub": sub, "role": "authenticated", "aud": "authenticated", "aal": "aal1", "iat": now, "exp": now + 1800}))
    return body + "." + b64(hmac.new(os.environ["JWT_SECRET"].encode(), body.encode(), hashlib.sha256).digest())
desks = json.load(open(sys.argv[1] + "/raw.json"))
if len(desks) < 1:
    sys.exit("no sessions today: run supabase/perf/generate.sh first")
for d in desks:
    d["token"] = token(d.pop("staff"))
json.dump(desks, open(sys.argv[1] + "/desks.json", "w"))
rows = max(len(d["students"]) for d in desks)
scans = [(i, d["students"][n]) for n in range(rows) for i, d in enumerate(desks) if not d["offline"] and n < len(d["students"])]
json.dump(scans, open(sys.argv[1] + "/scans.json", "w"))
print(len({d["center"] for d in desks if not d["offline"]}), "centers,", len(scans), "students to scan")
if len(scans) < int(sys.argv[2]):
    sys.exit("not enough students for this rate and time")
PY
before=$(db -c "select count(*) from public.attendance")
docker run --rm --network host -v "$PWD:/scripts:ro" -v "$dir:/data:ro" --user "$(id -u):$(id -g)" \
  -e BASE_URL="$(get API_URL)" -e PUBLISHABLE_KEY="$(get PUBLISHABLE_KEY)" -e RATE="${1:-300}" -e SECONDS="${2:-40}" \
  "$K6" run --quiet --no-usage-report /scripts/attendance.js
echo "new attendance rows: $(($(db -c "select count(*) from public.attendance") - before))"
db -c "select case when exists (select 1 from public.attendance where business_date >= current_date - 1
         group by session_id, student_id having count(*) > 1) then 'FAILED: somebody counted twice' else 'nobody counted twice' end"
