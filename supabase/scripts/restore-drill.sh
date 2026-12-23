#!/usr/bin/env bash
# Restore drill: backs up the LOCAL database, restores it into an empty server
# and proves that nothing is missing: every table row by row, structure, rules,
# jobs, and the money books. Changes nothing in the running stack.
# Usage: supabase/scripts/restore-drill.sh        (any data; generate.sh first)
set -euo pipefail
src=supabase_db_centers_app; new=centers_app_restore
image=$(docker inspect "$src" --format '{{.Config.Image}}')
docker image inspect "$image" >/dev/null 2>&1 || image="public.ecr.aws/$image"
dir=$(mktemp -d)
trap 'docker rm -f -v "$new" >/dev/null 2>&1 || true; rm -rf "$dir"' EXIT
clock() { echo "$(($(date +%s) - ${1})) s"; }

# What must be equal on both sides.
cat > "$dir/compare.sql" <<'SQL'
set timezone = 'UTC';
create function pg_temp.rows(p regclass) returns text language plpgsql as $$
declare r text;
begin
  execute format('select count(*) || '' '' || coalesce(sum(hashtextextended(t::text, 0)::numeric), 0) from only %s t', p) into r;
  return r;
end $$;
select 'rows ' || c.oid::regclass || ' ' || pg_temp.rows(c.oid) from pg_class c
  where c.relkind = 'r' and c.relnamespace::regnamespace::text in ('public', 'private', 'auth', 'supabase_migrations') order by 1;
select 'function ' || p.oid::regprocedure || ' ' || md5(pg_get_functiondef(p.oid)) || ' ' || md5(coalesce((select string_agg(x::text, ',' order by x::text) from unnest(coalesce(p.proacl, acldefault('f', p.proowner))) x), ''))
  from pg_proc p where p.pronamespace::regnamespace::text in ('public', 'private') and p.prokind <> 'a' order by 1;
select 'policy ' || md5(p::text) from pg_policies p order by 1;
select 'rls ' || c.oid::regclass || ' ' || c.relrowsecurity || c.relforcerowsecurity || ' ' || md5(coalesce((select string_agg(x::text, ',' order by x::text) from unnest(coalesce(c.relacl, acldefault('r', c.relowner))) x), ''))
  from pg_class c where c.relkind in ('r', 'p') and c.relnamespace::regnamespace::text in ('public', 'private') order by 1;
select 'trigger ' || md5(pg_get_triggerdef(t.oid)) || t.tgenabled::text from pg_trigger t join pg_class c on c.oid = t.tgrelid
  where not t.tgisinternal and c.relnamespace::regnamespace::text in ('public', 'private', 'auth') order by 1;
select 'index ' || md5(indexdef) from pg_indexes where schemaname in ('public', 'private') order by 1;
-- Without parentheses: a restored rule is written with fewer of them.
select 'constraint ' || coalesce(conrelid::regclass::text, '-') || ' ' || conname || ' ' || md5(translate(pg_get_constraintdef(oid), '()', '')) || convalidated from pg_constraint
  where connamespace::regnamespace::text in ('public', 'private') order by 1;
select 'job ' || jobname || ' ' || schedule || ' ' || md5(command) || active from cron.job order by 1;
select 'setting ' || rolname || rolconfig::text from pg_roles where rolname in ('anon', 'authenticated') order by 1;
SQL

start=$(date +%s)
docker exec "$src" pg_dumpall -U supabase_admin --globals-only --no-role-passwords > "$dir/globals.sql"
docker exec "$src" pg_dump -U supabase_admin -d postgres -Fc -Z1 > "$dir/backup"
echo "backup: $(du -h "$dir/backup" | cut -f1) in $(clock "$start")"

start=$(date +%s)
docker run -d --name "$new" -e POSTGRES_PASSWORD="$(date +%s%N)" -e JWT_SECRET=unused-in-the-drill -e JWT_EXP=900 "$image" >/dev/null
for _ in $(seq 60); do docker logs "$new" 2>&1 | grep -q 'init process complete' && docker exec "$new" pg_isready -q -U supabase_admin && break; sleep 1; done
on() { docker exec -i "$new" "$@"; }
on psql -U supabase_admin -d template1 -q -v ON_ERROR_STOP=1 -c 'drop database postgres with (force)' -c 'create database postgres'
# The roles exist already; what matters here are their settings.
on psql -U supabase_admin -d template1 -q < "$dir/globals.sql" >/dev/null 2>&1 || true
docker cp -q "$dir/backup" "$new:/tmp/backup"
on pg_restore -U supabase_admin -d postgres -j 4 /tmp/backup 2> "$dir/errors" || true
on psql -U supabase_admin -d postgres -q -c 'analyze'
echo "restore into an empty server: $(clock "$start")"
if grep -q 'error:' "$dir/errors"; then
  echo "errors while restoring:"; grep -A1 'error:' "$dir/errors" | head -20
fi

docker exec -i "$src" psql -U supabase_admin -d postgres -qAtX -v ON_ERROR_STOP=1 < "$dir/compare.sql" > "$dir/before" &
on psql -U supabase_admin -d postgres -qAtX -v ON_ERROR_STOP=1 < "$dir/compare.sql" > "$dir/after" & wait
if ! diff "$dir/before" "$dir/after" > "$dir/diff"; then
  echo "FAILED: the restored database differs"; head -60 "$dir/diff"; exit 1
fi
echo "equal: $(grep -c '^rows' "$dir/after") tables row by row, $(grep -vc '^rows' "$dir/after") functions, rules, indexes and jobs"
on psql -U supabase_admin -d postgres -qAtX -v ON_ERROR_STOP=1 <<'SQL'
select format('books: %s receipts, %s piasters collected, ledger and allocations agree: %s', count(*), sum(p.amount_piasters),
  (select sum(gross_piasters) from public.revenue_allocations) = sum(p.amount_piasters)) from public.payments p;
SQL
echo "OK"
