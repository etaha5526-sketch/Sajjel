# Progress

A new session must be able to continue from this file plus DECISIONS, ASSUMPTIONS and THREAT_MODEL.

## Status

| Phase | Name | Status |
|---|---|---|
| 0 | Foundations (repo, tooling, skeletons, guards, CI) | ✅ Done (2026-12-21) |
| 1 | Identity & tenancy core | ✅ Done (2026-12-21) |
| 2 | Teacher invitations, catalog (subjects/packages) | ✅ Done (2026-12-22, roadmap steps 2 and 8) |

## Phase 0 — Foundations

### Plan (as executed)
- **Repo:** monorepo layout, `CLAUDE.md`, `.gitignore`, `.env.example`, `.editorconfig`, docs set.
- **Backend:** `supabase init` (CLI 3.x uses `supabase/config.jsonc`), hardened config (ADR-0009, ADR-0010), baseline lockdown migration (ADR-0006), pgTAP global guards, empty seed.
- **App:** Flutter 3.50.3 project `centers_app`, flavors `public`/`admin` with separate entrypoints and routers (ADR-0004), env via `--dart-define-from-file` (ADR-0003), branding config, theme tokens, Arabic-first l10n with RTL, bundled font (ADR-0008), `Money` (integer piasters), sealed `Failure` + localized messages, Android hardening.
- **CI:** Flutter format/analyze/test/build per flavor; Supabase migrations from scratch + lint + pgTAP; Deno lint/check; gitleaks, osv-scanner, Semgrep.
- **Risks noted:** Flutter Material moved to `material_ui` (ADR-0007); Android/iOS builds cannot run in the cloud dev container (no Android SDK / macOS) — CI builds Android.

### Done
- Supabase: migration `20261221191332_baseline_lockdown.sql` — anon has no access to `public`; default privileges revoked for future objects; `private` schema for helpers; per-role statement/idle timeouts.
- pgTAP `supabase/tests/database/000_guards.test.sql` (9 checks): RLS enabled+forced on every table, every table has a policy, anon has no table/sequence/function/schema privileges, no app function executable by PUBLIC, every `SECURITY DEFINER` function sets `search_path = ''`, no default grants to anon/authenticated. **9/9 pass.**
- `supabase db lint --schema public,private`: no errors.
- Flutter: `flutter analyze` → no issues; `flutter test` → **33 tests pass** (money math incl. exhaustive allocation, env validation, WCAG contrast of theme tokens, architecture guards, RTL widget test, text scaling ×2, native app names in sync with branding).
- Android: flavors `public` / `admin` (`.admin` suffix), `allowBackup=false`, no cloud backup/device transfer, cleartext blocked in release (debug allows only the local stack), R8 minify + shrink, release log stripping.
- Local secret scan (gitleaks): no leaks.
- **CI green on GitHub** (commit `6ec1d24`): Flutter format/analyze/test/release builds for both flavors, database migrations from scratch + lint + pgTAP, Deno, gitleaks, osv-scanner, Semgrep.

### Demo script (try Phase 0)
1. Start the backend:
```bash
supabase start
```
2. Run the database guards:
```bash
supabase test db
```
3. Run the app checks:
```bash
cd app && flutter analyze && flutter test
```
4. Run the public app on an Android emulator (copy `app/env/example.env.json` to `app/env/dev.env.json` first):
```bash
cd app && flutter run --flavor public -t lib/main_public.dart --dart-define-from-file=env/dev.env.json
```
   You should see the Arabic welcome screen, right-to-left, with the temporary app name from `AppBranding`.
5. Run the admin flavor the same way with `--flavor admin -t lib/main_admin.dart`: it shows the admin placeholder screen with a different app name.

### Open issues (tracked TODOs)
| ID | Issue | Owner |
|---|---|---|
| P0-1 | iOS flavors (schemes + xcconfigs per flavor/env) and iOS hardening; needs a macOS build host. | Dev, before first iOS build |
| P0-2 | Release signing for Android: the build uses `key.properties` when it exists (2026-12-23, `RELEASE.md`). The owner still has to make the key. | Dev, release phase |
| P0-3 | ~~Android build not verified~~ Done 2026-12-21: CI builds obfuscated release APKs for both flavors (green). | — |
| P0-4 | ~~Pin GitHub Actions and scanner Docker images to commit SHAs / digests.~~ Done 2026-12-21. Add a dependency-update routine (Dependabot/Renovate) for these pins. | Dev, Phase 1 |
| P0-5 | Create Supabase cloud projects `dev`, `staging`, `prod`; enable PITR on prod; perform and record a restore drill. | Owner + Dev |
| P0-6 | GitHub: set default branch to `main`, delete temporary branch `claude/access-check`, protect `main` (require CI + PR). | Owner |
| P0-7 | Legal review for Egypt PDPL (Law 151/2020) before launch. The executive regulations give until about 1 November 2026 to comply, so a launch in 2027 has **no grace period**: licenses, storage in the EU and children's data must be settled first (`LAUNCH.md`). | Owner |

## Phase 1 — Identity & tenancy core

### Plan (as executed)
- **Schema** (`20261221201107_identity_tenancy.sql`): `centers`, `accounts`, `center_members`, `staff_permissions`, `teachers` (Teacher ID), `students` (per-center number, soft delete), `feature_flags`, `audit_log` partitioned by month in `private` with a `pg_cron` job, private counters / activation codes / rate limits. Membership helpers (`SECURITY DEFINER`, `search_path = ''`), audit triggers, Custom Access Token Hook (ADR-0013).
- **RPCs** (`20261221201251_identity_rpcs.sql`): `register_student`, `regenerate_activation_code`, `lookup_teacher_by_code` (rate-limited, name only), `admin_set_center_status`, `admin_set_account_disabled` (also bans in Auth and revokes sessions), and `svc_*` functions callable only by `service_role`.
- **Edge Functions** (`supabase/functions/`, ADR-0014, ADR-0015): `auth-login`, `teacher-signup`, `student-activate`, `account-change-password`, `account-reset-password`, `admin-create-center`, `owner-create-staff`; `supabase/scripts/bootstrap-admin.ts`.
- **App** (ADR-0016): `supabase_flutter` with sessions only in secure storage, `AuthRepository` over the Edge Functions, router redirects per sign-in state, screens for every sign-in path, forced password change, admin TOTP enrollment/verification in the admin flavor only.

### Done
- pgTAP: **181 tests pass** (global guards; role × table × operation incl. cross-tenant and teacher-multi-center; RPCs, activation, rate limiting, reset matrix, hook claims, partitions, bootstrap-once, ban + session revocation).
- Edge Functions: `deno fmt/lint/check` clean; 6 unit tests; **end-to-end contract test** (`supabase/scripts/test-functions.sh`) covering admin bootstrap → TOTP → center creation → forced change → staff → student registration/activation → lockout → teacher signup → resets → disabling. Runs in CI against the local stack.
- App: `flutter analyze` clean; **56 tests pass** (claims parsing, error mapping, password hints, public/admin redirect matrices, widget flows for every sign-in path, password-field hardening, admin MFA).
- gitleaks: no leaks (test passwords are generated per run).

### Demo script (try Phase 1)
1. Start the backend (Docker running):
```bash
supabase start -x studio,imgproxy,vector,logflare,realtime,storage-api,postgres-meta,mailpit,supavisor
```
2. Run all backend tests (resets the local DB):
```bash
supabase test db
```
```bash
supabase/scripts/test-functions.sh
```
3. Create the first admin on the local stack (values from `supabase status -o env`):
```bash
SUPABASE_URL=http://127.0.0.1:54321 SUPABASE_SECRET_KEY=<SECRET_KEY> deno run --allow-env --allow-net supabase/scripts/bootstrap-admin.ts platform.admin "Platform Admin"
```
4. Put the local URL and `PUBLISHABLE_KEY` in `app/env/dev.env.json` (copy of `example.env.json`), then run the admin app on an emulator. On an Android emulator use `http://10.0.2.2:54321` as the URL.
```bash
cd app && flutter run --flavor admin -t lib/main_admin.dart --dart-define-from-file=env/dev.env.json
```
5. Sign in, scan the QR code with an authenticator app, enter the code: the admin home opens. (Creating centers from the admin UI comes in a later phase; for now call `admin-create-center` as the contract test does.)
6. Run the public app the same way with `--flavor public -t lib/main_public.dart`: create a teacher account and see the Teacher ID on the home screen; sign in as the center owner and get forced to change the password.

### Open issues (tracked TODOs)
| ID | Issue | Owner |
|---|---|---|
| P1-1 | **App widget done (step 6).** Still open: real Turnstile site key and secret for staging and prod, and a check of the widget on a real phone. | Owner + Dev, before staging |
| P1-2 | ~~Alert the center owner about repeated lockouts.~~ Done in step 16: shown on his dashboard. | — |
| P1-3 | **Done on Android (step 6).** iOS part moves to P0-1. | Closed |
| P1-4 | Admin UI for centers (create/suspend), staff management UI for owners, reset-password UI. Backend is done and tested. | Dev, Phase 2 |
| P1-5 | **dev: secrets set, functions and migrations deployed (2026-12-21); Auth dashboard settings applied (2026-12-22). Still open on dev: first admin, to be created when the admin app can enroll TOTP right away.** Hosted projects: set `IDENTITY_PEPPER` (≥ 32 random chars, never change after accounts exist), `TURNSTILE_SECRET_KEY`, `APP_ENV`, `ALLOWED_ORIGINS`; enable the custom access token hook; enable `Sb-Forwarded-For` trust in Auth settings; turn on leaked-password protection if the plan allows. | Owner + Dev, with P0-5 |
| P1-6 | `EXPLAIN (ANALYZE, BUFFERS)` of the policy helpers at seeded volume (500 centers, 50k students) and record in PERF_BASELINE. | Dev, before release |

## Deployments

| Date | Env | What | Result |
|---|---|---|---|
| 2026-12-21 | dev | Migrations `20261221191332` … `20261221214500`; 7 Edge Functions; secrets by owner | Guards verified on the live DB (8/8 tables RLS forced, 0 anon grants, 0 anon-executable functions, partitions + cron present). Advisors: security 0029 accepted (ADR-0018); performance: unindexed FK fixed, "unused index" findings expected on an empty DB. Smoke test passed. Token check showed `exp − iat = 3600` and no `app_role` claim: the Auth dashboard settings in P1-5 are still pending. |
| 2026-12-22 | dev | Auth dashboard settings by owner | Verified with live requests: direct signup refused (`signup_disabled`), token lifetime 900 s, `app_role` claim present (hook on), TOTP enrollment works, session IP is the client's (forwarding on), own-row read through RLS works. Not verifiable from outside: minimum length 8 and leaked-password protection (our functions enforce the length and a local blocklist themselves). Test account removed. |
| 2026-12-22 | dev | Migrations `20261222110000`, `20261222110100` (roadmap step 2) | Functions, policies and columns match the local database (same fingerprints). All public tables RLS forced, 0 anon grants, 0 anon-executable functions, 3 cron jobs. Live anon calls to a new table and RPC refused (401). Advisors: only 0029 for the new RPCs (accepted, ADR-0018) and unused indexes on an empty DB. CI green on `a67e4c5`; the migrations were applied before that run was confirmed. |
| 2026-12-22 | dev | Migrations `20261222140000`, `20261222140100` (roadmap step 3) | Applied after CI was green on `77de69a`. Functions, policies, columns, constraints and indexes match the local database. RLS forced everywhere, 0 anon grants or functions, no history table rewritable by `service_role`, 4 cron jobs. Live anon calls refused (401). Advisors: only 0029 (accepted) and unused indexes. |
| 2026-12-22 | dev | Migrations `20261222170000`, `20261222170100`, `20261222170200` (roadmap step 4) | Applied after CI was green on `70cb714` (the Android build was re-run once: Maven Central had answered 429). Functions, policies, columns, constraints, indexes and trigger count match the local database. RLS forced everywhere, 0 anon grants or functions, no history table rewritable by `service_role`. Live anon calls refused (401). Advisors: only 0029 (accepted) and unused indexes. |
| 2026-12-22 | dev | Migrations `20261222200000` (step 5), `20261222210000` and function `account-reset-password` (step 6) | Applied after CI was green on `b27ab0f` and `e5513b7`. All fingerprints match the local database, RLS forced everywhere, 0 anon grants or functions. Live calls without a session are refused (401). Security advisors: only 0029. `owner-create-staff` on dev still has the old permission list; the new constraint makes it refuse the retired key with the same 422, so it is redeployed with its next change. |
| 2026-12-22 | dev | Migration `20261223090000` and function `admin-bootstrap` (step 7) | Applied after CI was green on `a5d3abd`. All fingerprints match the local database, RLS forced everywhere, 0 anon grants or functions; calls without a session answer 401. Security advisors: only 0029 (42 RPCs, intended). First admin created 2026-12-22 (must change the password and enroll TOTP at first login); `admin-bootstrap` on dev then replaced by a stub that answers 410. The owner deletes the function and its two secrets in the dashboard. |
| 2026-12-22 | dev | Migration `20261223150000` and function `owner-create-staff` (step 8) | Applied after CI was green on `12da854`. All fingerprints match the local database, RLS forced everywhere, 0 anon grants or functions; calls without a session answer 401. Security advisors: 0029 (48 RPCs, intended) and leaked-password protection off (needs a paid plan; our local blocklist applies). No admin sign-in has reached dev yet. |
| 2026-12-22 | dev | Migration `20261224090000` (step 9) | Applied after CI was green on `abb1928`. All fingerprints match the local database, RLS forced everywhere, 0 anon grants or functions; calls without a session answer 401. Security advisors: 0029 (58 RPCs, accepted) and leaked-password protection (paid plan). |
| 2026-12-22 | dev | Migration `20261225090000` (step 10) | Applied after CI was green on `d96c361`. All fingerprints match the local database, RLS forced everywhere, 0 anon grants or functions; calls without a session answer 401. Security advisors: 0029 (68 RPCs, accepted) and leaked-password protection (paid plan). |
| 2026-12-22 | dev | Migration `20261226090000` (step 11) | Applied after CI was green on `5752032`. All fingerprints match the local database, RLS forced everywhere, 0 anon grants or functions; calls without a session answer 401. Security advisors: 0029 (69 RPCs, accepted) and leaked-password protection (paid plan). |
| 2026-12-22 | dev | Migration `20261227090000` (step 12) | Applied after CI was green on `5fb95d3`. All fingerprints match the local database, RLS forced everywhere, 0 anon grants or functions; calls without a session answer 401. Security advisors: 0029 (75 RPCs, accepted) and leaked-password protection (paid plan). |
| 2026-12-22 | dev | Migration `20261228090000` (step 13) | Applied after CI was green on `30e9cf7`. All fingerprints match the local database, RLS forced everywhere, 0 anon grants or functions, 6 cron jobs; calls without a session answer 401. Security advisors: 0029 (81 RPCs, accepted), leaked-password protection (paid plan), and three accepted ones in the unexposed `private` schema: `job_problems` has RLS and no policy on purpose, and the two nightly procedures cannot carry `set search_path` because they commit per center (every name in them is qualified, only the owner may run them). |
| 2026-12-22 | dev | Migration `20261229090000` (step 14) | Applied after CI was green on `f275d42`. All fingerprints match the local database, 56 triggers, RLS forced everywhere, 0 anon grants or functions, 6 cron jobs; calls without a session answer 401. Security advisors as before (0029 now 93 RPCs, accepted). |
| 2026-12-23 | dev | Migrations `20261230090000` (step 15) and `20261231090000` (step 16) | Applied after CI was green on `21dd2bb` and `6ffa5e1`. All fingerprints match the local database, 62 triggers, 8 cron jobs, RLS forced on every public table, 0 anon grants or functions; calls without a session answer 401. Security advisors as before (0029 now 105 RPCs, accepted), plus `stats_dirty` without a policy and two more nightly procedures, accepted for the same reasons. |
| 2026-12-23 | dev | Migration `20270101090000`, functions `whatsapp-worker` and `whatsapp-webhook`, Vault `project_url` (step 17) | Applied after CI was green on `3fbbacd` (the Android build was re-run: Maven Central had answered 429). All fingerprints match the local database, 63 triggers, 11 cron jobs, RLS forced on every public table, 0 anon grants or functions, no feature flag on. Worker without or with a wrong key 403, webhook without a signature 401, wrong verify token 403, RPCs without a session refused. Security advisors as before. No provider secrets yet, so nothing can be sent. |
| 2026-12-23 | dev | Migration `20270102090000` (step 18) | Applied after CI was green on `51a8214`. All fingerprints match the local database, 65 triggers, 12 cron jobs, RLS forced on every public table, 0 anon grants or functions, no job problems; calls without a session answer 401. Security advisors as before (0029 now 124 RPCs, accepted; `center_suspensions` without a policy is in the unexposed `private` schema). |
| 2026-12-23 | dev | Migration `20270103090000` (billing dates) | Applied after CI was green on `66b7e8d`. All fingerprints match the local database, 65 triggers, 12 cron jobs, RLS forced on every public table, 0 anon grants or functions; calls without a session answer 401. Security advisors as before (0029 now 126 RPCs, accepted; `billing_terms` and `invoice_extensions` without a policy are in the unexposed `private` schema). |
| 2026-12-23 | dev | Migrations `20270104090000` (login hardening) and `20270105090000` (privacy); functions `auth-login`, `student-activate`, `teacher-signup`, `account-change-password`, `account-reset-password` | Applied after CI was green on `881b716`. All fingerprints match the local database, 65 triggers, 12 cron jobs, RLS forced on every public table, 0 anon grants or functions. Tried with a temporary teacher, removed afterwards: setting a password directly at Auth answers 403, changing it through the function works and ends the old one, a deletion request can be made and taken back, the admin and owner functions answer 403. Security advisors as before (0029 now 131 RPCs, accepted). |
| 2026-12-24 | dev | Migration `20270106090000` (row security on four internal tables) | Applied after CI was green on `7605d80`. No table without forced row security is left, functions and jobs unchanged. Wrong sign-ins are still counted and lock the login (401 five times, then 429), activation with an unknown center answers 401. `check-hosted.sql`: all ok except `whatsapp-queue`, because WhatsApp is switched on for one center while Meta is not connected. |

## Roadmap step 2 — Catalog, teachers, enrollments, guardians (database)

Follows the 20-step roadmap agreed with the owner; it covers part of the phase prompts' Phase 1.
- Migrations `20261222110000` (tables, policies) and `20261222110100` (RPCs): subjects, prices, packages with split, invitations, agreements, enrollments, guardian contacts and consents, student QR token.
- pgTAP: **361 tests** in total; new guard: every foreign key has a covering index.
- Try it: `supabase db reset && supabase test db`; the flow in `030_catalog_teachers.test.sql` is the demo script (no screens yet, they come in steps 8 and 9).
- Open: the teacher is not yet notified when his terms change (needs the outbox, step 4); a teacher without an agreed share must be handled when payments are built (A18).

## Roadmap step 3 — Money (database)

- Migrations `20261222140000` (tables) and `20261222140100` (RPCs): `subscriptions`, `payments`, `revenue_allocations`, `cashbox_transactions`, `cashbox_days`; sell, collect, void, refund, cancel, pending-share resolution.
- Owner decisions recorded as A23–A26.
- pgTAP: **493 tests** in total. New `supabase/scripts/test-money-concurrency.sh` (20 parallel clients) runs in CI.
- Not here: using up sessions on attendance (steps 4 and 10), month close and payouts (step 13), cashbox day close and manual entries (step 15), receipt PDF and screens (step 12).

## Roadmap step 4 — Remaining tables and RPC skeletons (database)

- Migrations `20261222170000` (groups, timetable, sessions, attendance, exams, notes, center settings), `20261222170100` (in-app notifications, WhatsApp outbox, stats, month close, platform billing, AI-call tables) and `20261222170200` (`sync_attendance`, `calc_report`: authorization only, then 501).
- Owner decisions recorded as A30–A33.
- The teacher is now notified in the app when he is invited or his terms change.
- pgTAP: **818 tests** in total, including a read matrix of 23 tables × every role and every single staff permission.
- Not here: writing RPCs for these tables; they come with their modules (steps 8 to 18).

## Roadmap step 5 — Synthetic data and performance baseline

- `supabase/perf/generate.sh` loads the CLAUDE.md §8 volume into the local stack only, then checks every foreign key and that payments, allocations and cashbox agree. `supabase/perf/measure.py` times 17 hot queries and fails on a sequential scan or a missed budget.
- Baseline recorded in `docs/PERF_BASELINE.md`; every query is within budget.
- Migration `20261222200000`: faster lookup of a student's published exams.
- Not here: load with many clients at once (k6, steps 11 and 19).

## Roadmap step 6 — App gaps

- Owner decision A36: only the platform admin resets a student's password. Migration `20261222210000`, function `account-reset-password`; the staff permission `students.reset_password` is retired.
- App: Turnstile widget, password strength meter, idle lock with optional fingerprint or face, forced logout, screenshot blocking, root checks, Sentry (off without a DSN), logger without free text, Cairo dates, shared loading/empty/error widgets (ADR-0025, A37, A38).
- Dependabot opens grouped weekly updates; CI must pass before a merge.
- pgTAP: **821 tests** in total; the function contract test covers staff and owner being refused.
- Not verified on a device yet: Turnstile page, biometrics, screenshot blocking and root checks. They need a phone; first chance is the APK after step 7.
- Open: iOS side (P0-1), Sentry DSN and real Turnstile keys from the owner.

## Roadmap step 7 — Admin screens

- Owner decisions A39 (admin reads everything, audited), A40 (prices from next month), A41 (suspension is a full lock), A42 (student card and scanner, built in steps 9 to 14).
- Migration `20261223090000`: twelve `admin_*` RPCs, suspension ends sessions, tighter `students_select`. Function `admin-bootstrap`.
- App (admin flavor): dashboard; centers (search, create, rename, suspend, plan and discount, people); students of a center with full details; teachers directory; plans with discount tiers; activity log with a security filter; password reset and account lock for any login.
- pgTAP: **959 tests**; Flutter: **92 tests**; seven admin queries added to `measure.py`, all within budget at 50,000 students.
- Try it: `supabase db reset`, run the bootstrap script, then `flutter run --flavor admin -t lib/main_admin.dart`.
- Not here: feature-flag switches (steps 17 and 18), invoices (step 18).

## Roadmap step 8 — Center setup

- Migration `20261223150000`: staff permissions as one set, owner locks and unlocks his staff, groups, weekly timetable (A43 to A46, ADR-0027).
- App (public flavor): owner and staff home with only the allowed sections; center settings; staff; subjects with prices, groups and times; packages with a 100% split; teachers with shares and invitations. Teacher home: Teacher ID, open invitations, his centers with a switcher.
- pgTAP: **1038 tests**; Flutter: **109 tests**; the function contract test now runs the phase's acceptance path (center, owner, staff, teacher, invitation, subject, price, package). The app's own repositories were also run once against the local stack.
- Two queries added to `measure.py`: subjects list 4 ms, teacher home 3 ms at 50,000 students.
- Try it: `supabase db reset`, create a center from the admin app, then sign in as its owner in the public app.
- Not here: price history on screen (kept in the database), staff removal (locking is enough, A45).
- Not verified on a device yet.

### Fix after step 8 — hosted builds did not open (2026-12-22)
- Both dev APKs stopped at the startup check: `dart fix` had removed the two Turnstile defines from `AppEnv.fromDefines` because, without defines, they equal the default value. The parameters are now required, a CI test reads a full define file, and a failed start shows a message with a code instead of a blank screen.
- `Dev APK` now opens the app on an emulator (`app/tool/launch_check.sh`) before it hands anything over.

## Roadmap step 9 — Students

### Done
- Migration `20261224090000_students`: search text without Arabic spelling differences, short QR token, staff notes, RPCs to register, edit, search, archive, restore, enroll, import, print cards, scan, and the student's own page.
- App (`features/students/`): list with search and subject filter, registration with guardian, consent and subject, one-time activation code, student page, cards for printing (ten on an A4 sheet) or sending, import from Excel or CSV with a preview and a list of refused lines, camera scan. Teachers: their students and scan, without phones. Students: card, number, subjects and times.
- Tests: pgTAP 1,200; function tests 8; app tests for files, PDF, permissions, scanning, printing, import and large text.

### Demo script
1. Sign in as a center owner and open "الطلبة".
2. Add a student with a guardian and a subject. Print or send the card.
3. Open "مسح كارنيه" and scan the card: the student's page opens.
4. In the menu choose "إضافة طلبة من ملف", pick an .xlsx file with the columns "الاسم" and "التليفون", and add the students.
5. In the menu choose "طباعة كارنيهات" and print their cards.
6. Activate the student with the number and code from the card, then sign in as the student.

### Open issues
| ID | Issue | Owner |
|---|---|---|
| S9-1 | Scanning distance, printing and file picking were not tried on a real phone (no device in the cloud). | Owner, with the dev APK |
| S9-2 | The center's logo is not on the card; there is no logo upload yet. | Later step |

## Roadmap step 10 — Attendance online

### Done
- Migration `20261225090000_attendance_online`: sessions from the timetable, extra sessions, end, reopen and cancel, recording by card, number or list with cash at the door, corrections with a reason, session sheet, student month, report and absence list.
- App (`features/attendance/`): the day's sessions, continuous scan with sound, vibration and a colored result, session sheet, monthly report, student month (staff, teacher, the student himself), export to PDF and CSV.
- Tests: pgTAP 1,376; parallel recording in CI; app tests for scan results per role, retry, undo, corrections, ending, report, export and large text.

### Demo script
1. Sign in as a center owner, open "المواد", and give a subject a price and a weekly time for today.
2. Add two students to the subject and print their cards.
3. Open "الحضور": today's session is there. Tap "مسح الكارنيهات" and scan the first card.
4. The app says the student must pay. Choose cash, or let him in on his account.
5. Go back, open the session and tap "إنهاء الحصة": the second student becomes absent.
6. Tap the share button and open the sheet as PDF.
7. Open "كشف الحضور والغياب" for the month and turn on "الغياب بس".

### Open issues
| ID | Issue | Owner |
|---|---|---|
| S10-1 | Absence and "subscription ending" alerts are not sent (ADR-0029). | Step 17 |
| S10-2 | **Done in step 11.** Scanning needed internet. | Closed |
| S10-3 | Scan speed, tones and sharing were not tried on a real phone. | Owner, with the dev APK |
| S10-4 | No scan tone on iOS. | With the iOS build (P0-1) |

## Roadmap step 11 — Attendance offline

### Done
- Migration `20261226090000_attendance_offline`: `offline_pack` (what a phone keeps), `sync_attendance` (up to 200 records, one answer each, safe to repeat), planned sessions follow the timetable.
- App: encrypted local database, sessions, sheets and scanning without internet, cash at the door without internet, "waiting" and "needs review" bar and screen, background sync, warning before signing out.
- Tests: pgTAP 1,444; parallel recording with batches and payments in CI; 200 offline records with a lost answer and a killed app, cash, refusals, weak network, two users on one phone.
- Load: 300 scans a second across 200 centers, p95 12 ms (`docs/PERF_BASELINE.md`).

### Demo script
1. Sign in as a center owner with internet and open "الحضور" once.
2. Turn on airplane mode. Open today's session and tap "مسح الكارنيهات".
3. Scan students. The app says "اتحفظ على الموبايل". Take cash from one who has to pay.
4. Close the app completely, then open it again: the yellow bar still shows how many wait.
5. Turn airplane mode off. The bar disappears after a moment, and the sheet shows everybody once with the receipt.

### Open issues
| ID | Issue | Owner |
|---|---|---|
| S11-1 | Airplane mode, background sync and battery savers were not tried on a real phone. | Owner, with the dev APK |
| S11-2 | No background sync on iOS. | With the iOS build (P0-1) |

## Roadmap step 12 — Subscriptions and payments

### Done
- Migration `20261227090000_subscriptions_payments`: unpaid sessions covered by a later subscription (A68), `collect_dues`, `student_account`, `receipts`, `receipt_details`, `students_owing`, `renewals`.
- App: the student's account, selling with start date, discount (owner) and part payment, collecting one debt or all of them by any method, receipts (find, send, print at 80 mm, void, refund), who owes, renewals, and the student's own view.
- Scan screen: "اعمله اشتراك" sells and then records him; "استلام اللي عليه" collects at the door.
- Tests: pgTAP 1,558, Flutter 187, parallel selling, collecting and scanning in CI.

### Demo script
1. Sign in as a center owner. Give a subject a price per session and a price for a number of sessions.
2. Open today's session, scan a student and choose "يدخل ويتحسب عليه".
3. Open the student, then "الاشتراكات والفلوس": he owes one session.
4. Tap "اشتراك جديد" and choose the bundle. The app says that the session goes into the subscription. Pay a part of the price.
5. Tap "الإيصال" at the bottom, then "مشاركة" or "طباعة".
6. Open "اللي عليهم فلوس" from the start screen and collect the rest with one tap.
7. Open the receipt again and try "إلغاء الإيصال": the amount is due again.

### Open issues
| ID | Issue | Owner |
|---|---|---|
| S12-1 | Sending and printing receipts was not tried on a real phone. | Owner, with the dev APK |
| S12-2 | ~~Dues and renewals send no WhatsApp message.~~ Done in step 17 for ending and ended subscriptions. | — |

## Roadmap step 13 — Accounting and "احسبلي"

### Done
- Migration `20261228090000_accounting`: `calc_report`, `accounting_month`, `my_dues`, `pay_teacher`, `undo_teacher_payout`, `teacher_payouts`, `close_month`, nightly close and nightly reconciliation (ADR-0032, A74–A80).
- App: the center's accounts with every teacher's balance, "احسبلي" for a month or any period with each subject, PDF and CSV, paying a teacher, payment history with undo, closing a month; the teacher's own account over all his centers.
- Tests: pgTAP 1,733, Flutter 197, parallel payouts and both nightly jobs in CI.
- Speed: open month 20 ms, closed month 6 ms (`docs/PERF_BASELINE.md`).

### Demo script
1. Sign in as a center owner and open "الحسابات".
2. Tap a teacher: his share, the center's share, what students still owe and each subject.
3. Tap "اصرف للمدرس". More than the balance is refused. Pay a part.
4. Open "سجل الصرف" and undo it with a reason: the balance goes back.
5. Tap the calendar icon and choose any period, then share it as PDF.
6. Go back to "الحسابات". If last month is still open, close it.
7. Sign in as the teacher and open "حسابي": only his own share is there.

### Open issues
| ID | Issue | Owner |
|---|---|---|
| S13-1 | ~~Problems found by the nightly jobs are only in the database.~~ Done in step 16: the admin sees them. | — |

## Roadmap step 14 — Exams, grades and progress

### Done
- Migration `20261229090000_exams`: exams, grades with full change history, ranks, student history, reports and teacher notes, all through RPCs (ADR-0033, A81–A84).
- App, teacher: exam list, new exam, fast grade entry by number or card, "did not sit it", publishing, changes with a reason, history, notes. Center: the same screens, read only. Student: his grades, rank and chart. Report per subject, teacher and period; PDF and CSV everywhere.
- Tests: pgTAP 1,901, Flutter 220 (typing flow, lost internet, refused grade, what each role sees, large text on a small phone).
- Speed: saving one grade 5 ms, an exam sheet 16 ms, a student's history 4 ms (`docs/PERF_BASELINE.md`).

### Demo script
1. Sign in as a teacher, open a center and tap "الامتحانات والدرجات".
2. Tap "امتحان جديد", enter a name and the maximum grade, then save. The exam opens.
3. Type a student number and press next, type the grade and press done. The cursor goes back to the number.
4. Tap "تسجيل بالكارت" and scan a card: the grade is asked at once.
5. Tap "نشر الدرجات للطلبة". It says how many students still have no grade.
6. Change a grade: a reason is asked. Tap the student, then "سجل تعديلات الدرجة".
7. Tap the student, then "درجات الطالب": chart, average, and a new note.
8. Sign in as the student and open "درجاتي": only his grade and rank.
9. Sign in as the owner and open "الامتحانات والدرجات": he can look but not change. The icon at the top opens the report.

### Open issues
| ID | Issue | Owner |
|---|---|---|
| S14-1 | ~~Notes marked for the guardian report wait for the report itself.~~ Done in step 17. | — |
| S14-2 | Card scanning for grades was not tried on a real phone. | Owner, with the dev APK |

## Roadmap step 15 — Cashbox and financial reports

### Done
- Migration `20261230090000_cashbox`: manual entries, cash moved in or out, closing and reopening a day, entry list, closed days, reports from a rollup, nightly check (ADR-0034, A85–A89).
- App: the drawer now, recording an expense, income or moved cash, closing with the counted cash and the difference, entries with filters and undo, closed days with reopening, report by method, item, staff and day with PDF and CSV.
- Tests: pgTAP 2,059, Flutter 235, closing while money comes in (CI).
- Speed: report 1.5 ms, drawer 10 ms, an expense 3 ms (`docs/PERF_BASELINE.md`).

### Demo script
1. Sign in as the owner and open "الخزنة".
2. Tap "حط كاش في الدرج" and enter the opening balance.
3. Tap "مصروف", enter an amount and pick or type an item.
4. Collect a payment from a student: the drawer goes up by itself.
5. Tap "قفل اليوم" and enter a wrong count: the difference shows and a note is asked. Close it.
6. Open "الأيام المقفولة", tap the day, then "فتح اليوم تاني".
7. Open "تقرير الفلوس" and share it as PDF.

### Open issues
| ID | Issue | Owner |
|---|---|---|
| S15-1 | ~~A close with a difference is shown in the lists, but nobody is told.~~ Done in step 16: shown on the dashboard. | — |

## Roadmap step 16 — Dashboards

### Done
- Migration `20261231090000_dashboards`: daily rollup per subject and center with nightly and late jobs, one RPC per home, nightly problems for the admin, faster renewals (ADR-0035, A90–A93).
- App: center dashboard with period, notices, attendance and money charts; the teacher's day on his home; next sessions, subscriptions, grades and attendance on the student's home; kept answers show at once.
- Tests: pgTAP 2,135, Flutter 250.
- Speed: all within 100 ms at the largest center (`docs/PERF_BASELINE.md`).

### Demo script
1. Sign in as the owner and open "لوحة المتابعة".
2. Step to the month before, or pick any period.
3. Tap the line about ending subscriptions: the renewals list opens.
4. Sign in as a teacher: today's sessions, attendance rates and the last exams are on the home page.
5. Sign in as a student: next sessions, what is left of the subscriptions and the latest grades.
6. Turn off the internet and open the app again: the same figures show with the time they were saved.

### Open issues
None new.

## Roadmap step 17 — Guardian follow-up and WhatsApp

### Done
- Migration `20270101090000_guardian_messages`: message texts, queue with a key per message, weekly reports, absence and subscription alerts, quiet hours, per-center speed limit, delivery states, stop word, price per message, switches (ADR-0036, A94–A103).
- Edge Functions `whatsapp-worker` and `whatsapp-webhook`; `VoiceCallProvider` as an interface only.
- App: the center's message page (switches, consents, figures, log with "send again", preview), preview on the student's page; the admin's WhatsApp page and a switch per center. Consent to automated calls is built and hidden behind its flag.
- Tests: pgTAP 2,252; Edge unit and contract tests; `test-whatsapp.sh` in CI (parallel workers, one killed, refusals, lost answers); 20,250 messages in 28 s without a double.
- Speed: `docs/PERF_BASELINE.md`.

### Demo script
1. Sign in as the owner and open "رسايل أولياء الأمور": it says the service is off, and shows who agreed.
2. Tap "لسه موافقوش", open a student and record the guardian's consent.
3. Open "شكل التقرير الأسبوعي": the message as it would leave now.
4. Run the whole path without Meta:
```bash
supabase/scripts/test-whatsapp.sh
```
5. In the admin app open "رسايل الواتساب": texts to register at Meta, and the platform switch.

### Open issues
| ID | Issue | Owner |
|---|---|---|
| S17-1 | No real message was ever sent: it needs Meta's WhatsApp Business account, the approved texts and the secrets (RUNBOOK, WhatsApp). | Owner |
| S17-2 | Check the Graph API version (`WHATSAPP_API_VERSION`) in Meta's changelog before the first message; Meta's site cannot be reached from the build machine. | Dev, with S17-1 |

## Roadmap step 18 — Platform billing

### Done
- Migration `20270102090000_platform_billing.sql`: counting (student, subject) pairs, the month close, invoices, payments and their reversal, overdue and days of grace, the nightly job `platform-billing` and its check. ADR-0037, A104 to A112.
- Owner: "فاتورة البرنامج" with the running month and how it adds up, the invoices, their details, export and receipts, and a note on the home page while something is due. Staff see none of it.
- Admin app: "الفواتير والإيرادات" with twelve months of billed and collected money, the centers past the days of grace, usage of every center in any month, invoices with filters, recording and undoing a payment, and the invoices on a center's page.
- Tests: pgTAP `170_platform_billing.test.sql` (six subjects count six, the same pair once, tier edges, discounts, closed months, running twice, payments, roles, other centers), app tests for both sides, and the bill's lines adding up to its total. Numbers in PERF_BASELINE.

### Demo script
1. Admin app: set a plan for a center, open "الفواتير والإيرادات", then "استخدام السناتر".
2. As the center's owner open "فاتورة البرنامج": the same number of subscriptions and the same total.
3. Locally, to see an invoice without waiting for the 5th: `select private.issue_due_invoices('<center id>', date '<the 5th of next month>');`, twice. The second time issues nothing.
4. Admin app: open the invoice, record a part of the amount, then undo it with a reason.

### Open issues
| Id | Issue |
|---|---|
| S18-1 | No month has been closed on the hosted project yet; the first is on 5 January 2027. Look at the admin's list of problems on that day. |
| S18-2 | Not tried on a real phone. |

## Visual identity (2026-12-23)

### Done
- The identity chosen by the owner: logo on the welcome screen, colors, top bar, cards, launcher icons and launch screens for both apps, PDF colors. Rules and sources in `docs/BRAND.md`, choices in ADR-0038.
- No database, rule or screen flow changed. Contrast tests cover the new pairs.

### Open issues
| Id | Issue |
|---|---|
| B-1 | The name is temporary. Several apps share it; an official trademark search in Egypt is due before launch (launch is planned for October 2027). |
| B-2 | The iOS icon and launch screen were never built or seen (with P0-1). |

## Billing dates and the new look (2026-12-23)

### Done
- Migration `20270103090000`: the admin sets the day of issue, the days to pay and the days before locking, and gives one invoice more time with a reason (ADR-0039, A113 to A115). The list of centers shows since when each one pays, when the running month ends and what is owed.
- Main pages behind a bottom bar for every role and the admin, a home page with figures first, the rest in groups that open and close, colored icons, small movements, and phone bars in the color of the page (ADR-0040, `docs/BRAND.md`).
- The printed and sent student card and the card on the student's home page follow the identity. The QR kept its size and was read back by a decoder from both.
- Tests: pgTAP for the dates and the extension; widget tests for the bar per permission, the back button, reduced motion, both billing forms and the billing lines at double text size; contrast of the accents. All hot queries measured again.

### Demo script
1. Admin app: open "الفواتير", then "مواعيد الفواتير", and change the days to pay.
2. Open an unpaid invoice and give it more time; as the center's owner open the same invoice and see the reason.
3. Open "السناتر": every center shows its billing lines.

### Open issues
| Id | Issue |
|---|---|
| L-1 | The bars, the movements and the speed were not tried on a real phone. |

## Roadmap step 19 — Hardening, the part without a paid plan (2026-12-23)

### Done
- **Security review** (`SECURITY_REVIEW.md`): four findings fixed, two accepted. A script calls every function with another center's ids as every role, and runs in CI.
- **Mixed load test** on the full data: all targets met at 352 requests a second (`PERF_BASELINE.md`).
- **Restore drill** with 5.6 GB: every row equal after 92 to 121 s. Runs in CI on small data. RUNBOOK now has the real restore, undoing a release, incidents and alerts.
- **Store readiness:** signing with an upload key outside git, size limit in CI, privacy policy and terms (drafts) in the app, account deletion on request, a copy of the center's data for its owner, an accessibility audit of the main pages as a test (`RELEASE.md`, ADR-0042).
- **Documents:** `ADMIN_GUIDE.md`, `KNOWN_LIMITATIONS.md`, `RELEASE.md`.

### Demo script
1. Signed out: open the privacy policy from the first screen.
2. As any user: account menu, "حذف الحساب", ask, then take it back.
3. As a center owner: "المزيد", "السنتر", "نسخة من بيانات السنتر". The zip opens in Excel.
4. As the admin: "المزيد", "المتابعة", "طلبات حذف الحسابات".

### Not done
| Id | Issue |
|---|---|
| S19-1 | Staging on the paid plan: load at 3× the target, the security sweep, point-in-time recovery, alerts tried for real, leaked-password protection (P0-5). |
| S19-2 | A real phone: cold start, TalkBack, scanning, the zip in Excel. |
| S19-3 | Owner: upload key, final name and application id, lawyer for the two texts, a public page with them, Sentry DSN. |
| S19-4 | Owner, each hosted project: Auth settings "require current password" and the higher limit for token refreshes. |

## Roadmap step 20 — Launch, prepared (2026-12-24)

### Done
- `LAUNCH.md`: calendar back from October 2027, the gates, launch day, the first weeks.
- Workflow `Release`: signed store file or admin APK, with a rehearsal that needs no secrets.
- `check-hosted.sql`: eleven checks of a hosted project. Its first run on dev found four internal tables without row security (not reachable by anybody); fixed in `20270106090000`, and the guard test now covers them.
- `site/build.py`: the public pages for the stores, from the same texts as the app. Not published.
- Store texts in Arabic, as a draft.

### Not done
Production project, publishing, and everything marked "owner" in `LAUNCH.md`. Nothing was bought or published.

## Next
Steps 1 to 18 and the free part of step 19 are done. What is left of step 19 needs the paid plan (planned for summer 2027) and people: see "Not done" above. The part of step 20 that can be done early is done (below). The launch itself is planned for October 2027 and follows `LAUNCH.md`; its gates are open.
