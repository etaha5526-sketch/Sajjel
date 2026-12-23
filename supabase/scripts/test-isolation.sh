#!/usr/bin/env bash
# One center's people try every API function and table with another center's ids
# (IDOR, OWASP API1). Needs synthetic data: supabase/perf/generate.sh 20 2000 10.
# Everything runs in one transaction that is rolled back.
set -euo pipefail
cd "$(dirname "$0")"
{ cat test-isolation.sql; echo 'rollback;'; } | docker exec -i supabase_db_centers_app psql -U supabase_admin -d postgres -q
