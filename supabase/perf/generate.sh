#!/usr/bin/env bash
# Loads synthetic data into the LOCAL stack (resets it first). Default is the
# volume of CLAUDE.md §8: 500 centers, 50,000 students, about 5M attendance rows.
# Usage: supabase/perf/generate.sh [centers] [students] [weeks]
set -euo pipefail
cd "$(dirname "$0")/.."
supabase db reset >/dev/null 2>&1
docker exec -i supabase_db_centers_app psql -U supabase_admin -d postgres -q \
  -v centers="${1:-500}" -v students="${2:-50000}" -v weeks="${3:-34}" < perf/generate.sql >/dev/null
docker exec -i supabase_db_centers_app psql -U supabase_admin -d postgres -qAt <<'SQL'
vacuum analyze;
call private.close_billing();
analyze public.billing_usage, public.platform_invoices;
select format('%s centers, %s students, %s attendance, %s payments, %s invoices, %s',
  (select count(*) from public.centers), (select count(*) from public.students),
  (select count(*) from public.attendance), (select count(*) from public.payments),
  (select count(*) from public.platform_invoices), pg_size_pretty(pg_database_size('postgres')));
SQL
