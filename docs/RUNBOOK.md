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
4. Run `supabase/scripts/check-hosted.sql` in the SQL editor; every row must say ok, or be explained. Then the security and performance advisors; record accepted findings in PROGRESS.
5. Smoke test with the publishable key: `GET` → 405; unknown login → 401 `invalid_credentials`; signup without CAPTCHA → 400; anon REST/RPC → `permission denied for schema public`.

### Hosted Auth settings (not applied from `config.jsonc`; set in the dashboard per project)
Disable signups; JWT expiry 900 s; TOTP MFA enabled; minimum password length 8; custom access token hook `pg-functions://postgres/private/custom_access_token_hook`; trust `Sb-Forwarded-For` from secret keys; leaked-password protection if the plan allows; require the current password; rate limit for token refreshes 3000 per 5 minutes (it is per address, and mobile networks put thousands of phones behind one).

## Backups and restore
- Enable point-in-time recovery on prod. Target **RPO ≤ 5 min, RTO ≤ 1 h** (to confirm with the owner and plan tier).
- Restoring a backup also needs the same `IDENTITY_PEPPER`; without it no one can sign in.
- A full copy also needs the Vault: `project_url` and `worker_key` are encrypted for one project. After restoring into a **new** project create both again (see WhatsApp).
- Until the paid plan, RPO is as old as the last copy. The Free plan keeps none for us, which is acceptable only while there is no real data.

### Restore drill
Rehearses the whole thing on the local stack: backup, an empty server, restore, then a comparison of every table row by row and of all functions, policies, grants, triggers, indexes, constraints and jobs. It also runs in CI on small data.
```bash
supabase/scripts/restore-drill.sh
```

| Date | Data | Backup | Restore | Result |
|---|---|---|---|---|
| 2026-12-23 | 500 centers, 50,000 students, 5.1 million attendance rows, 1.2 million receipts, 5.6 GB | 843 MB in 27 to 31 s | 92 to 121 s | Equal: 116 tables row by row, 1,386 functions, rules, indexes and jobs. Receipts, ledger and allocations agree to the piaster. |

Repeat on staging with point-in-time recovery before launch, then every three months.

### Restoring for real
1. Stop writing: suspend the centers concerned in the admin app. Note the time.
2. Decide on the moment to go back to: the last minute before the damage.
3. Restore into a **new** project first whenever there is time, and compare. Restoring over production loses everything after that moment.
4. Set the function secrets again (the same `IDENTITY_PEPPER`), the Vault secrets and the hosted Auth settings.
5. Check: `select * from private.job_problems order by 1 desc limit 50;`, one center's receipts of the day, one sign-in per role, one scan.
6. Point the app at the project if its address changed (a new release), then tell the centers what was lost.

## Undoing a release
- **App:** stop the rollout in the store console. A store never goes back to an older version: build the last good code with a higher build number.
- **Edge Functions:** deploy the files of the last good commit again. No state is lost.
- **Migrations are never edited or deleted.** Write a new migration that undoes the change:
  1. Functions: create the last good version again, copied from the earlier migration.
  2. A new column or table: leave it, unused. Drop it in a later release, when no app version reads it.
  3. Changed data: only from a restored copy, table by table, never by guessing.
- To make this possible a release never removes what the previous app version needs. Add first, move the app, remove later.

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
Write down the time of every step. First stop the damage, then look for the cause.

| Level | What | Answer within |
|---|---|---|
| 1 | One center sees another's data, money is wrong, nobody can sign in, a secret leaked | At once, day or night |
| 2 | Recording attendance or payments fails for some; messages repeat | 1 hour |
| 3 | A report is slow, one screen fails | Next working day |

### Where to look
1. https://status.supabase.com: is it them?
2. Dashboard, Reports: CPU, connections, slow queries. Logs: Auth, API, Postgres, Edge Functions.
3. Admin app: "مشاكل المراجعة الليلية" and the audit log.
4. `select * from private.job_problems order by 1 desc limit 50;` and `select jobid, status, return_message, start_time from cron.job_run_details order by start_time desc limit 20;`

### Nobody can sign in
1. Look at the Auth and function logs. 429 means the hosted Auth limits (see Hosted Auth settings); 500 a missing secret, usually `IDENTITY_PEPPER`.
2. Attendance goes on offline on phones that are signed in: tell the centers not to sign out.
3. One address locked after many failures opens by itself within 15 minutes. To open it at once: `delete from private.rate_limits where bucket like 'login-ip:%';`

### Slow or down under load
1. `select pid, now() - query_start as age, state, wait_event, left(query, 120) from pg_stat_activity where state <> 'idle' order by age desc;`
2. Stop one bad query with `select pg_cancel_backend(<pid>);`.
3. If the CPU is full for normal traffic, take a larger compute size. It restarts the database: about two minutes.
4. Compare with `PERF_BASELINE.md` afterwards.

### One center saw another's data
1. Suspend nothing yet if it is one function: take the right to call it away, `revoke execute on function public.<name> from authenticated;`.
2. Find who saw what: audit log, API logs of the function.
3. Run `supabase/scripts/test-isolation.sh` against the same version, and add the case it missed.
4. Tell the owner of the platform at once. The data protection law sets short deadlines for telling the authority and the people concerned; a lawyer decides.

### Money is wrong
1. `select * from private.reconcile('<center id>', '-infinity');`
2. Never correct a row by hand. Receipts are taken back with a new entry, in the app.
3. Find the cause before anything else, then correct through a reviewed migration.

### A secret leaked
| Secret | What to do |
|---|---|
| Supabase secret key | Make a new one in the dashboard, set it, delete the old one |
| `WHATSAPP_TOKEN`, `WHATSAPP_APP_SECRET` | New ones in Meta, set the function secrets |
| `worker_key` | Update the Vault secret |
| `TURNSTILE_SECRET_KEY` | Rotate in Cloudflare |
| `IDENTITY_PEPPER` | **Never replace it.** Alone it only lets somebody compute a login's hidden address, which is useless without the password; treat it as a finding and look for how it leaked |
| Admin password or phone | Change the password, sign out everywhere, remove the TOTP factor in the dashboard and enroll again |
| Android upload key | Ask Google for a reset in the Play Console |

Then delete it from where it was, and check the audit log and API logs since it leaked.

### Messages went out wrongly
Switch the service off in the admin app: it stops every center at once. What waits stays in the outbox.

### Afterwards
Within three days: what happened, when it was noticed, what it cost, the test or alert that would have caught it. Write it into `PROGRESS.md`.

## Alerts
| Alert | Where | State |
|---|---|---|
| Nightly money and billing checks | `job_problems`, admin app | Works; failures are simulated in pgTAP (`120`, `140`, `170`) |
| Errors in the app and the functions | Sentry: new error, more than 1% of sessions | Needs the DSN (owner) |
| Database CPU over 80% for 10 minutes, connections over 80%, disk over 80% | Supabase reports | Needs staging; test each once |
| p95 of the API over 300 ms, errors over 0.1% | Supabase logs | Needs staging |
| Sign-in failures much above normal, messages waiting over 30 minutes or given up | SQL checks on a schedule | Before launch |
| The app is reachable | Any uptime service on the health endpoint, every minute | Owner |
