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

## Environments
Separate Supabase projects for `dev`, `staging`, `prod`. Real data never leaves prod. (Projects not created yet.)

## Backups and restore
- Enable point-in-time recovery on prod. Target **RPO ≤ 5 min, RTO ≤ 1 h** (to confirm with the owner and plan tier).
- Restore drill: not yet performed — required before launch; record date and result here.

## Incidents
To be written with the observability phase (Sentry, alerts).
