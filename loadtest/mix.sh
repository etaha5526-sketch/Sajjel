#!/usr/bin/env bash
# Runs mix.js against the LOCAL stack. First: supabase/perf/generate.sh (its
# sessions belong to the day it runs). Tokens are signed with the local test
# secret for synthetic people; nothing here works on a hosted project.
# Usage: loadtest/mix.sh [reads per second] [scans per second] [logins per second] [seconds]
set -euo pipefail
cd "$(dirname "$0")"
K6=grafana/k6@sha256:3d8e5c7f1d53ec59408c2ffbd9943602a0985ffcbd4a2430ec00f3ffca89796e
reads="${1:-300}"; scans="${2:-50}"; logins="${3:-2}"; seconds="${4:-40}"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
chmod 755 "$dir"
status=$(cd ../supabase && supabase status -o json 2>/dev/null)
get() { python3 -c 'import json, sys; print(json.loads(sys.argv[1])[sys.argv[2]])' "$status" "$1"; }
db() { docker exec -i supabase_db_centers_app psql -U supabase_admin -d postgres -qAtX -v ON_ERROR_STOP=1 "$@"; }
export JWT_SECRET PASSWORD
JWT_SECRET=$(get JWT_SECRET); PASSWORD="Tp-$(python3 -c 'import uuid; print(uuid.uuid4())')"

db > "$dir/raw.json" <<'SQL'
-- Start from no scans today, so that every scan is a new row.
set session_replication_role = replica;
delete from public.attendance a using public.class_sessions s
where s.id = a.session_id and a.business_date = s.business_date and s.business_date = private.center_today(s.center_id);
delete from private.rate_limits;
set session_replication_role = origin;
select json_build_object(
  'students', (select json_agg(user_id) from (select user_id from public.students where user_id is not null order by md5(id::text) limit 8000) x),
  'teachers', (select json_agg(json_build_object('user', user_id, 'center', center_id)) from public.center_members where role = 'teacher'),
  'staff', (select json_agg(json_build_object('user', user_id, 'center', center_id, 'student', student) order by center_id, user_id) from (
    select distinct on (m.center_id) m.center_id, m.user_id, (select s.id from public.students s where s.center_id = m.center_id limit 1) as student
    from public.center_members m join public.staff_permissions p using (center_id, user_id) where m.role = 'center_staff' order by m.center_id, m.user_id) x),
  'scans', (select json_agg(json_build_array(center_id, session, student_id) order by n, center_id) from (
    select s.center_id, s.id as session, e.student_id, row_number() over (partition by s.center_id order by s.id, e.student_id) as n
    from public.class_sessions s join public.enrollments e on e.center_id = s.center_id and e.subject_id = s.subject_id and e.group_id = s.group_id and e.ended_at is null
    where s.business_date = private.center_today(s.center_id) and s.status = 'scheduled') x),
  'logins', (select json_agg(username) from (select username from public.accounts where kind = 'center_owner' order by username limit 200) x));
SQL
python3 - "$dir" $((scans * seconds)) > "$dir/logins.sql" <<'PY'
import base64, hashlib, hmac, json, os, sys, time
def b64(b): return base64.urlsafe_b64encode(b).rstrip(b"=").decode()
now = int(time.time())
def token(sub):
    body = ".".join(b64(json.dumps(p).encode()) for p in (
        {"alg": "HS256", "typ": "JWT"},
        {"sub": sub, "role": "authenticated", "aud": "authenticated", "aal": "aal1", "iat": now, "exp": now + 1800}))
    return body + "." + b64(hmac.new(os.environ["JWT_SECRET"].encode(), body.encode(), hashlib.sha256).digest())
raw = json.load(open(sys.argv[1] + "/raw.json"))
save = lambda name, value: json.dump(value, open(f"{sys.argv[1]}/{name}.json", "w"))
save("students", [{"token": token(u)} for u in raw["students"]])
save("teachers", [{"token": token(t["user"]), "center": t["center"]} for t in raw["teachers"]])
save("staff", [{"token": token(s["user"]), "center": s["center"], "student": s["student"]} for s in raw["staff"]])
desk = {s["center"]: i for i, s in enumerate(raw["staff"])}
save("scans", [[desk[c], s, st] for c, s, st in raw["scans"]])
if len(raw["scans"]) < int(sys.argv[2]):
    sys.exit("not enough students for this rate and time")
save("logins", [{"username": u, "password": os.environ["PASSWORD"]} for u in raw["logins"]])
# Login emails as _shared/identity.ts makes them with the local pepper.
pepper = b"local-development-pepper-not-secret-000000"
print("set session_replication_role = replica;")
print("create temp table p as select extensions.crypt('%s', extensions.gen_salt('bf', 10)) as hash;" % os.environ["PASSWORD"])
for u in raw["logins"]:
    mail = hmac.new(pepper, f"login:u:{u}".encode(), hashlib.sha256).hexdigest()[:40] + "@accounts.invalid"
    print(f"""update auth.users set email = '{mail}', encrypted_password = (select hash from p), confirmation_token = '', recovery_token = '',
  email_change = '', email_change_token_new = '' where id = (select user_id from public.accounts where username = '{u}');""")
PY
db < "$dir/logins.sql"
rm "$dir/logins.sql" "$dir/raw.json"
( for _ in $(seq $((seconds / 5))); do sleep 5; db -c "select count(*) filter (where state = 'active') || ' active, ' || count(*) || ' connections' from pg_stat_activity where backend_type = 'client backend'"
  docker stats --no-stream --format '{{.Name}} {{.CPUPerc}} {{.MemUsage}}' 2>/dev/null | sed 's/supabase_//; s/_centers_app//' | tr '\n' ';'; echo; done ) > "$dir/stats" 2>&1 &
docker run --rm --name centers_app_k6 --network host -v "$PWD:/scripts:ro" -v "$dir:/data:ro" --user "$(id -u):$(id -g)" \
  -e BASE_URL="$(get API_URL)" -e PUBLISHABLE_KEY="$(get PUBLISHABLE_KEY)" -e READS="$reads" -e SCANS="$scans" -e LOGINS="$logins" -e SECONDS="$seconds" \
  "$K6" run --quiet --no-usage-report /scripts/mix.js || failed=1
wait
echo "--- halfway:"; sed -n "$((seconds / 10 * 2 - 1)),$((seconds / 10 * 2))p" "$dir/stats"
exit "${failed:-0}"
