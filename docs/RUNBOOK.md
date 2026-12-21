# Runbook

## Local development

### Prerequisites
- Flutter 3.50.3 stable (Dart 3.14.3)
- Supabase CLI 3.7.0, Docker
- Deno 2.9.9 (Edge Functions)

### Start the backend
```bash
supabase start
```
```bash
supabase db reset
```
```bash
supabase test db
```

### Run the app
1. Copy `app/env/example.env.json` to `app/env/dev.env.json` and fill in the local URL and publishable key printed by `supabase start`.
2. Run:
```bash
cd app && flutter run --flavor public -t lib/main_public.dart --dart-define-from-file=env/dev.env.json
```

### Checks before every commit (regression guard)
```bash
cd app && dart format --set-exit-if-changed . && flutter analyze && flutter test
```
```bash
supabase db reset && supabase test db
```
Edge Function unit + end-to-end contract tests (resets the local DB):
```bash
supabase/scripts/test-functions.sh
```

## First admin (once per environment)
Run from a trusted machine; the password is read from `ADMIN_PASSWORD` or prompted, never typed on the command line. A second run is refused.
```bash
SUPABASE_URL=<project url> SUPABASE_SECRET_KEY=<secret key> IDENTITY_PEPPER=<same pepper as the functions> APP_ENV=<env> deno run --allow-env --allow-net supabase/scripts/bootstrap-admin.ts <username> "<display name>"
```
Then sign in to the admin app and enroll TOTP immediately.

## Edge Function secrets (per environment)
| Secret | Notes |
|---|---|
| `IDENTITY_PEPPER` | ≥ 32 random characters. **Never change it after accounts exist**: logins are derived from it (ADR-0014). Back it up with the database backups. |
| `TURNSTILE_SECRET_KEY` | Required outside `local`; signup/activation fail closed without it. |
| `APP_ENV` | `dev`, `staging` or `prod`. |
| `ALLOWED_ORIGINS` | Comma-separated web origins for CORS; empty for mobile-only. |

## Environments
Separate Supabase projects for `dev`, `staging`, `prod`. Real data never leaves prod. (Projects not created yet.)

## Backups and restore
- Enable point-in-time recovery on prod. Target **RPO ≤ 5 min, RTO ≤ 1 h** (to confirm with the owner and plan tier).
- Restoring a backup also needs the same `IDENTITY_PEPPER`; without it no one can sign in.
- Restore drill: not yet performed — required before launch; record date and result here.

## Incidents
To be written with the observability phase (Sentry, alerts).
