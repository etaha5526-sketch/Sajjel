# Runbook

## Local development

### Prerequisites
- Flutter 3.50.3 stable (Dart 3.14.3)
- JDK 21 (Android lint needs it; the app still targets Java 17)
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

For a hosted project also set in the env file (public values, never the secret key):
- `TURNSTILE_SITE_KEY`: the site key from Cloudflare Turnstile. On dev use Cloudflare's always-pass test key `1x00000000000000000000AA`, which matches the test secret set there.
- `TURNSTILE_ORIGIN`: an https origin whose host name is listed in the Turnstile widget settings. On dev, the project URL.
- `SENTRY_DSN`: optional; empty turns error reports off.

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
Guardian messages end to end with a stand-in for Meta (resets the local DB; `100 225` sends 20,250):
```bash
supabase/scripts/test-whatsapp.sh
```

## First admin (once per environment)
Run from a trusted machine; the password is read from `ADMIN_PASSWORD` or prompted, never typed on the command line. A second run is refused.
```bash
SUPABASE_URL=<project url> SUPABASE_SECRET_KEY=<secret key> IDENTITY_PEPPER=<same pepper as the functions> APP_ENV=<env> deno run --allow-env --allow-net supabase/scripts/bootstrap-admin.ts <username> "<display name>"
```
Then sign in to the admin app and enroll TOTP immediately.

Without a computer (hosted projects):
1. Deploy the function `admin-bootstrap`.
2. The owner adds the Edge Function secrets `BOOTSTRAP_ADMIN_USERNAME` and `BOOTSTRAP_ADMIN_PASSWORD` (12+ characters) in the dashboard.
3. Send one empty POST to `/functions/v1/admin-bootstrap`; it answers 201 once.
4. The owner signs in, changes the password and enrolls TOTP, then deletes both secrets and the function.

## Test APK for dev
Run the workflow `Dev APK` by hand with a fresh RSA public key. It puts the APKs, encrypted, on a draft release; delete that draft after the download. Decrypt: `openssl pkeyutl -decrypt -inkey <private key> -pkeyopt rsa_padding_mode:oaep -pkeyopt rsa_oaep_md:sha256 -in key.enc -out key`, then `openssl enc -d -aes-256-ctr -pbkdf2 -in apk.enc -out apk.tar -pass file:key`, and compare `apk.sha256`. The workflow opens the app on an emulator first and adds the screenshot `launch.png`. Debug-signed (P0-2): a phone must uninstall the previous test build first.

## Edge Function secrets (per environment)
| Secret | Notes |
|---|---|
| `IDENTITY_PEPPER` | ≥ 32 random characters. **Never change it after accounts exist**: logins are derived from it (ADR-0014). Back it up with the database backups. |
| `TURNSTILE_SECRET_KEY` | Required outside `local`; signup/activation fail closed without it. **dev only** uses Cloudflare's official always-pass test secret until the app has the widget (P1-1); staging/prod need a real key. |
| `APP_ENV` | `dev` or `staging`. Anything else, or missing, on a hosted project means `prod`. `local` is decided only by a local Supabase URL (ADR-0017). |
| `ALLOWED_ORIGINS` | Comma-separated web origins for CORS; empty for mobile-only. |

## WhatsApp (per environment)
Nothing is sent until every step is done.
1. In Meta Business: create a WhatsApp Business app and phone number, verify the business, and make a permanent token of a system user with `whatsapp_business_messaging` only.
2. Check the current Graph API version in Meta's changelog. If it is not the default in `_shared/whatsapp.ts`, set `WHATSAPP_API_VERSION`.
3. Set the Edge Function secrets `WHATSAPP_TOKEN`, `WHATSAPP_PHONE_NUMBER_ID`, `WHATSAPP_APP_SECRET` and `WHATSAPP_VERIFY_TOKEN` (any long random text).
4. In the Meta app, set the webhook to `https://<project>.supabase.co/functions/v1/whatsapp-webhook` with the same verify token, and subscribe to `messages`.
5. Register the four texts of the admin app's WhatsApp page as templates: same name, language Arabic, category Utility.
6. Tell the database where the worker lives (SQL editor, once):
```sql
select vault.create_secret('https://<project>.supabase.co', 'project_url');
```
7. In the admin app, open "رسايل الواتساب", mark each text once Meta shows it as approved, switch the service on, then switch it on for each center.

**It stops sending:** look at the function's log, at `job_problems` (admin app, "مشاكل المراجعة الليلية") and at the failures in the message log. Code 190 is an expired token, 130429 is Meta's rate limit. Switching the platform off in the admin app stops everything at once.
**Changing the worker key:** update the Vault secret `worker_key`; both sides read it from there.

## Environments
Separate Supabase projects for `dev`, `staging`, `prod`. Real data never leaves prod.

| Env | Project ref | State |
|---|---|---|
| dev | `tpryfgfsyovzavteujwl` (eu-west-1, Free) | Migrations: see the Deployments table in PROGRESS.md; deploy only after CI is green on the exact commit; 8 functions deployed (`verify_jwt` off, ADR-0015); secrets `APP_ENV`, `IDENTITY_PEPPER`, `TURNSTILE_SECRET_KEY` set by the owner. Smoke test passed 2026-12-21. |
| staging | — | not created |
| prod | — | not created (needs a paid plan for PITR) |

### Deploying to a hosted project (ADR-0018)
1. Apply each new file in `supabase/migrations/` in order, with its exact content and its file name (without the timestamp) as the migration name.
2. Set the stored version to the file's timestamp so the history matches the repo: `update supabase_migrations.schema_migrations set version = '<timestamp>' where name = '<name>';`
3. Deploy each function with entrypoint `<name>/index.ts`, files `deno.json`, `<name>/index.ts` and every `_shared/*.ts` it imports, and `verify_jwt = false`.
4. Run the security and performance advisors; record accepted findings in PROGRESS.
5. Smoke test with the publishable key: `GET` → 405; unknown login → 401 `invalid_credentials`; signup without CAPTCHA → 400; anon REST/RPC → `permission denied for schema public`.

### Hosted Auth settings (not applied from `config.jsonc`; set in the dashboard per project)
Disable signups; JWT expiry 900 s; TOTP MFA enabled; minimum password length 8; custom access token hook `pg-functions://postgres/private/custom_access_token_hook`; trust `Sb-Forwarded-For` from secret keys; leaked-password protection if the plan allows; require the current password; rate limit for token refreshes 3000 per 5 minutes (it is per address, and mobile networks put thousands of phones behind one).

## Backups and restore
- Enable point-in-time recovery on prod. Target **RPO ≤ 5 min, RTO ≤ 1 h** (to confirm with the owner and plan tier).
- Restoring a backup also needs the same `IDENTITY_PEPPER`; without it no one can sign in.
- Restore drill: not yet performed — required before launch; record date and result here.

## Nightly money jobs
`close-months` (01:23 UTC) closes finished months, `reconcile-money` (01:53 UTC) compares rollups and closed months with the ledger. Both write problems to one table, which should stay empty:
```sql
select * from private.job_problems order by 1 desc limit 50;
```
A difference means a bug: find the cause before correcting anything. To check one center now:
```sql
select * from private.reconcile('<center id>', '-infinity');
```

## Platform billing
- The job `platform-billing` runs every night at 02:07 UTC. From the day of issue (5th unless changed) it issues the invoices of the month before, and makes up for months it missed.
- What went wrong is in the admin app under "مشاكل المراجعة الليلية". To run it again, which never issues anything twice:
```sql
call private.close_billing();
```
- The dates are changed in the admin app, on the billing page. They count for the invoices issued after that. More time for one invoice is given on the invoice itself.
- A center gets its first invoice only after it has a plan. The admin's billing page counts the centers without one.

## Incidents
To be written with the observability phase (Sentry, alerts).
