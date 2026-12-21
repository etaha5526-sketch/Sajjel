#!/usr/bin/env bash
# Runs Edge Function unit + contract tests against the local stack.
# Requires: `supabase start` (with edge-runtime). Resets the DB first so the
# contract test starts from an empty database (it bootstraps the admin).
set -euo pipefail
cd "$(dirname "$0")/.."
supabase db reset >/dev/null
eval "$(supabase status -o env | grep -E '^(API_URL|PUBLISHABLE_KEY|SECRET_KEY)=')"
export API_URL PUBLISHABLE_KEY SECRET_KEY
# The bootstrap script and functions read the same local defaults.
export SUPABASE_URL="$API_URL" APP_ENV=local
cd functions
deno test --allow-env --allow-net tests/
