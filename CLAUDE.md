# Educational Centers Management App — Master Instructions

> Put this file in the repository root as `CLAUDE.md`. Claude Code reads it at the start of every session.
> Read it fully before every task. If a phase prompt conflicts with this file, this file wins unless the phase prompt says "OVERRIDE".

## 0. App name (temporary)

The product name is NOT final. Never hard-code it in code or strings.
- Keep it in one place: `app/lib/core/config/app_branding.dart` (Arabic name, English name, tagline) plus the native display-name files (`AndroidManifest`/`Info.plist`, flavors).
- All user-facing text that mentions the app name must read it from that config.
- Use the neutral code name `centers_app` for package names, repo folders and bundle ids until the final name is chosen. Document in `docs/RENAME.md` the exact steps to rename later.
- Brand colors (identity chosen by the owner on 2026-12-23, `docs/BRAND.md`): primary green `#0B3D33`, accent gold `#E3C27E`, neutral `#4A5B56`, white. They are theme tokens so they can change in one file.

## 1. What we are building

A multi-tenant mobile app (Flutter, Android + iOS) that runs educational centers ("سناتر"). One platform owner (the "Admin", the person who owns the product) onboards centers. Each center is a completely isolated tenant. Teachers have ONE global account and can work in many centers. Students belong to exactly one center.

Core modules: center management, student registration (unique per-center ID + QR), attendance (scan or type ID, works offline), subscriptions & payments (3 models), teacher/center accounting with the "احسبلي" (Calculate) report, exams & grades, parent follow-up (weekly WhatsApp reports), center cashbox (الخزنة), dashboards, platform billing for the Admin, and groundwork for AI phone calls (schema only, not implemented now).

Glossary (Arabic term → identifier to use in code): سنتر=`center`, حصة=`class_session`, مادة=`subject`, باكدج=`package`, اشتراك=`subscription`, ولي أمر=`guardian`, خزنة=`cashbox`, احسبلي=`calc_report`, مدرس=`teacher`, موظف=`staff`, صاحب السنتر=`center_owner`, أدمن=`platform_admin`.

## 2. How you must work

1. **Plan first.** At the start of each phase write a short plan (files, tables, screens, risks) and then implement. For anything non-trivial use plan mode.
2. **Small, verified steps.** Commit after each coherent step with a clear message. Never leave the main branch broken.
3. **Regression guard (mandatory on every change).** Before finishing any change: (a) the full test suite passes, (b) `flutter analyze` has zero warnings, (c) migrations apply cleanly from an empty database, (d) RLS tests pass, (e) the change does not slow down hot paths (compare with the benchmarks in `docs/PERF_BASELINE.md`), (f) the change does not weaken security. If a change breaks an earlier feature, fix it in the same change.
4. **Do not invent business rules.** Where a rule is missing, use the default in section 14, record it in `docs/ASSUMPTIONS.md` (rule, default chosen, where implemented), and continue. Ask the user only if you are blocked, or if the decision is security-critical or irreversible.
5. **Keep memory in the repo.** Maintain `docs/PROGRESS.md` (phase status, what is done, what is next), `docs/DECISIONS.md` (short ADRs for every non-obvious technical choice), `docs/ASSUMPTIONS.md`, `docs/THREAT_MODEL.md`. A new session must be able to continue from these files alone.
6. **Use the latest stable tooling and APIs.** Check the installed Flutter/Dart version and the current official docs (flutter.dev, dart.dev, supabase.com/docs, pub.dev) before using any API. Do not use deprecated APIs or abandoned packages. If a package I recommend below is unmaintained or superseded, pick the maintained successor and write a one-line ADR.
7. **Definition of done for every phase:** acceptance criteria met, tests written and green, docs updated, no TODOs without an issue entry in `docs/PROGRESS.md`, and a short demo script of how to try the feature.
8. **Secrets never go in git.** No keys, passwords, tokens or real personal data in the repo, logs, tests, screenshots or seeds. Use `.env` files that are git-ignored, plus `.env.example`.

## 3. Technology stack (decided)

**Client:** Flutter (latest stable) with Dart 3 features (records, patterns, sealed classes, extension types, null safety). Material 3. Impeller. Two flavors from one codebase: `public` (students, teachers, centers) and `admin` (platform admin screens compiled ONLY into the admin flavor through a separate entrypoint, distributed privately, never on public stores). Environments: `dev`, `staging`, `prod`.

Recommended packages (verify maintenance first): `flutter_riverpod` + `riverpod_annotation`/generator, `go_router`, `freezed` + `json_serializable`, `supabase_flutter`, `drift` with SQLCipher for the encrypted offline database, `flutter_secure_storage`, `mobile_scanner`, `qr_flutter`, `pdf` + `printing`, `fl_chart`, `intl` + `flutter_localizations`, `connectivity_plus`, `workmanager` (background sync), `sentry_flutter`, `share_plus`, `local_auth` (optional biometric re-lock for owner/staff/admin), `very_good_analysis` lint rules.

**Backend:** Supabase only: PostgreSQL (+ RLS), Auth, Edge Functions (Deno/TypeScript, strict mode), Storage, `pg_cron`, Vault for secrets. Use the current Supabase API-key model (publishable key in the app; secret/service key ONLY inside Edge Functions and never shipped in the app). Use the Supabase CLI for local development, migrations (`supabase/migrations`), seed data, and tests.

**Repo layout (monorepo):**
```
app/          Flutter app (feature-first, clean layers)
supabase/     migrations/, functions/, tests/ (pgTAP), seed.sql (local only), config.toml
docs/         PROGRESS.md, DECISIONS.md, ASSUMPTIONS.md, THREAT_MODEL.md, PERF_BASELINE.md, RUNBOOK.md
loadtest/     k6 scripts
.github/workflows/  CI
```

**Flutter architecture:** feature-first folders (`features/auth`, `centers`, `students`, `attendance`, `subscriptions`, `payments`, `accounting`, `exams`, `guardians`, `cashbox`, `dashboards`, `teachers`, `admin`). Inside each feature: `data` (repositories, DTOs, local/remote sources), `domain` (entities, use-cases, pure Dart), `presentation` (screens, widgets, controllers). UI never calls Supabase directly; only repositories do. Money is NEVER a `double`: store and compute integer minor units (piasters) and format at the edge. Errors are typed (sealed `Failure` classes) and shown as friendly Arabic messages; never show raw exceptions.

## 4. Multi-tenancy and data model principles

- Every tenant-owned table has `center_id uuid not null` (indexed, usually as the first column of composite indexes). No exceptions.
- **RLS is enabled and forced on every table in every exposed schema; default is deny.** The `anon` role has no table or function access. Every table has explicit policies per role. CI fails if any table lacks RLS or any policy is missing tests.
- Do not rely on the client for isolation. Isolation is enforced in the database.
- RLS performance: keep policies simple; use `(select auth.uid())` and `(select ...)` wrappers so the planner caches them; read role and center from JWT claims set by a Custom Access Token Hook where possible; use `SECURITY DEFINER` helper functions (with `set search_path = ''`, fully qualified names, `revoke all ... from public`) for membership checks; index every column used in a policy.
- Privileged writes (anything creating auth users, touching money, closing periods, resetting passwords) go through `SECURITY DEFINER` RPCs or Edge Functions that re-check authorization and validate input. Never expose raw INSERT/UPDATE on sensitive tables.
- Append-only data: payments, receipts, ledger/allocations, cashbox transactions, audit log, attendance events. No UPDATE/DELETE privileges; corrections are new reversing rows with a reason and actor.
- All timestamps `timestamptz` (UTC). Business dates use the center's timezone (default `Africa/Cairo`, which has daylight saving; use the tz database, never fixed offsets).
- Every row records who and when: `created_by`, `created_at` (and `updated_*` where mutable). Every money/attendance/permission/account action is also written to `audit_log` (append-only, partitioned by month).
- Soft delete (`deleted_at`) for students, teachers-in-center, subjects, packages. Hard deletes only via an audited retention job.
- Use constraints for correctness: foreign keys, `check` constraints, unique indexes, enums or lookup tables. Money columns `bigint` minor units with `check (amount >= 0)` where applicable.
- Big tables (`attendance`, `audit_log`, `notification_outbox`, usage events) use native range partitioning by month, with a `pg_cron` job that pre-creates future partitions. Add the matching indexes per partition.

## 5. Roles and the permission matrix (authoritative)

Roles: `platform_admin`, `center_owner`, `center_staff`, `teacher`, `student`. (Reserved for later, do not build UI: `guardian`.)

| Area | Admin | Center owner | Center staff | Teacher | Student |
|---|---|---|---|---|---|
| Create/suspend centers, create center login, set plan/discount | Yes | No | No | No | No |
| Own center profile & settings | No (support only) | Yes | No | No | No |
| Staff accounts + their permissions | No | Yes | No | No | No |
| Teachers directory (all teachers, all centers) | Read all, disable/enable | Only members of own center | No | Self | No |
| Teacher invitations | No | Create/cancel | Only with `teachers.invite` | Accept/reject own | No |
| Teacher agreements (revenue share) | Read | Set | No | Read own | No |
| Subjects / packages / prices | Read | Manage | With `catalog.manage` | Read own subjects | Read own enrolled |
| Student personal data | Read all, every look audited (owner decision A39) | Full | By permission | Name, number, grade of students in OWN subjects only; never guardian phone or finance | Own record |
| Attendance: record | No | Yes | With `attendance.record` | Own sessions (if center allows) | No |
| Attendance: read | Read all (audited) | All | By permission | Own subjects | Own |
| Subscriptions / collect payment | Read all (audited) | Yes | With `payments.collect` | No | Read own balance & receipts |
| Void/refund a payment | No | Yes | With `payments.void` | No | No |
| Teacher accounting + "احسبلي" | No | All teachers | With `accounting.view` | Own dues only (across his centers) | No |
| Exams & grades: write | No | Yes | With `exams.manage` | Own subjects | No |
| Exams & grades: read | Read all (audited) | All | By permission | Own subjects | Own |
| Teacher notes | No | All | By permission | Write own; visibility flags | Only notes flagged student-visible |
| Cashbox (الخزنة) | No | Yes | With `cashbox.manage` | No | No |
| Parent reports & WhatsApp settings | No | Yes | With `guardians.manage` | No | No |
| Platform billing & invoices | Yes | Read own invoices | No | No | No |
| Audit log | All | Own center | No | No | No |
| Admin dashboard | Yes | No | No | No | No |

Staff permission keys (owner assigns per staff member): `students.read`, `students.write`, `attendance.record`, `attendance.edit`, `catalog.manage`, `teachers.invite`, `payments.collect`, `payments.void`, `receipts.print`, `accounting.view`, `exams.manage`, `cashbox.manage`, `guardians.manage`, `reports.view`. Enforce them in RLS/RPCs, not only in the UI. Hide UI the user cannot use, but never rely on hiding.

Teacher visibility rule: a teacher sees a student only if the student is enrolled in at least one subject taught by that teacher in that center. Different centers never see each other's data, including the same teacher's other centers.

## 6. Accounts and authentication (authoritative)

Supabase Auth is the identity store. Real emails/phones are NOT required for login, so internally map every login name to a synthetic email on a domain we control (for example `<normalized-login>@accounts.<our-domain>`), disable email confirmation and all outbound auth emails, and never display the synthetic email. Password recovery by email is disabled; recovery is done by the owner/admin as described below.

**Admin (platform owner):** created once by a secure bootstrap script. Username + password. TOTP MFA is REQUIRED (AAL2) for every admin Edge Function/RPC. Admin screens exist only in the `admin` flavor.

**Center account:** created by the Admin from the admin screen with a username and a password (generated or typed). The password is shown once to the Admin; it is never stored retrievable. First login forces a password change. The center owner can then create staff accounts (username + password + permissions) and reset staff passwords. Usernames are globally unique, case-insensitive, 4–32 chars `[a-z0-9._-]`.

**Teacher:** self-registers from "Create teacher account" (username, password, full name, phone) and later logs in from "Teacher login". Protect signup with CAPTCHA (Cloudflare Turnstile or hCaptcha through Supabase Auth) and rate limits. On creation the teacher receives a permanent, unguessable, short **Teacher ID** (for example 8–10 chars Crockford base32 plus check character) shown in his profile with a copy/share button. A new teacher can see nothing until he accepts an invitation. The Admin sees every teacher in the "Teachers" section and can disable one.
Invitation flow: the center enters a Teacher ID, the app shows only the teacher's display name for confirmation, the center sends an invitation (optionally with proposed revenue share). The teacher sees pending invitations in his invitations page (including the proposed terms) and can accept or reject. Accepting creates the center membership and a versioned agreement. Lookups by Teacher ID are rate-limited and never reveal anything except the display name.

**Student:** has NO self-registration. The center registers the student and gets a center-scoped numeric **Student ID** (auto sequence; the center may set a custom one if unique within the center), plus the student's QR code. The student logs in with: Center code + Student ID + password.
First-time activation: the student enters Center code + Student ID, then creates his own password. **Security addition (default ON, setting per center): a one-time activation code** printed on the student card / shown to the center staff at registration, required in the activation step; it expires and works once. Reason: a numeric ID alone can be guessed, letting an attacker activate someone else's account first. All error messages for wrong center/ID/code are identical (no account enumeration).
After activation the password can be changed ONLY from inside the student's account by entering the OLD password and then the new one (reject if same as old; enforce strength). If the student forgets the password, only the Admin can reset it, never the center (owner decision, 2026-12-22): the system generates a temporary random password shown once; the student logs in with it and is forced to set a new one immediately.

**Password and session rules (all roles):** minimum 8 characters, block common/leaked passwords and passwords equal to the username/ID/phone (use leaked-password protection if the plan supports it, plus a local blocklist); hash handling is Supabase's (never handle hashes yourself); changing a password revokes all other sessions; access tokens short-lived with refresh-token rotation; staff/owner/admin sessions auto-lock after inactivity and can re-unlock with biometrics (`local_auth`) when enabled; "log out from all devices" option.
**Login hardening:** all logins go through an Edge Function wrapper that resolves center code/ID/username to the internal identity, applies per-account and per-IP rate limiting with exponential backoff and temporary lock, writes security events, and returns the session. Failed attempts never reveal which part was wrong. Alert the owner of repeated lockouts.

## 7. Security requirements (non-negotiable)

Design to: OWASP MASVS (L1 plus the resilience controls listed here), OWASP ASVS L2 for Edge Functions, OWASP API Security Top 10, and Egypt's Personal Data Protection Law No. 151 of 2020 (the data includes minors; collect the minimum; keep consent records; support data export and deletion requests through the owner/Admin; recommend a legal review before launch).

Backend:
- RLS everywhere, default deny, tested with pgTAP for every role × table × operation (allowed and forbidden). Include cross-tenant tests (center A must never read/write center B) and teacher-multi-center tests.
- Every `SECURITY DEFINER` function: `set search_path = ''`, schema-qualified names, `revoke execute from public`, grant only to required roles, validate all inputs, no dynamic SQL except with `format('%I'/'%L')`.
- Edge Functions: strict TypeScript, schema validation (Zod) on all input, `verify_jwt` on except signature-verified webhooks, explicit authorization checks, no secrets in logs, consistent error format, idempotency keys for state-changing calls, timeouts, no wildcard CORS.
- Storage buckets are private with RLS; signed URLs are short-lived; validate file type and size.
- Secrets live in Edge Function secrets / Vault; rotate-able; separate per environment.
- Audit log is append-only (no UPDATE/DELETE privilege), records actor, role, action, entity, before/after summary, request id; sensitive values are never written to it.
- Backups: enable point-in-time recovery; document and test a restore in `docs/RUNBOOK.md`. Define RPO/RTO.
- Separate dev/staging/prod projects. Real data never leaves prod; load tests use synthetic data.

Mobile:
- Tokens only in `flutter_secure_storage` (Keystore/Keychain). Local offline database encrypted with SQLCipher; the key stored in secure storage. No personal data in logs, crash reports, analytics, screenshots, or clipboard.
- Release builds: obfuscation (`--obfuscate --split-debug-info`), R8/ProGuard, no debug logging, `allowBackup=false`, cleartext traffic blocked (network security config / ATS), only TLS 1.2+.
- Sensitive screens (finance, student personal data, passwords) use `FLAG_SECURE`/screenshot protection where the platform allows. Password fields disable suggestions/autofill caching and copy.
- Root/jailbreak and tamper detection: warn-and-log for center/teacher apps; block for the admin flavor.
- Certificate pinning only if you design a safe rotation strategy with backup pins and a remote kill switch; otherwise do not enable it (record the ADR).
- No third-party SDKs that send minors' data to advertising/analytics services. Crash reporting scrubs PII.
- Input validation on the client is a convenience only; the server validates everything again.

Process: STRIDE threat model in `docs/THREAT_MODEL.md` (update every phase); CI runs secret scanning (gitleaks), dependency audit (osv-scanner), static analysis (`flutter analyze`, `deno lint`, Semgrep), `supabase db lint`, and the Supabase security + performance advisors; a dependency update routine.

## 8. Performance and scale (target: 50,000 daily active users)

Assume 50k DAU ≈ 10–15k concurrent users at peak (session start times create bursts), mostly reads, with attendance scan bursts of hundreds of writes per second across centers. Design with at least 3× headroom.

Targets (verify with load tests; they are release gates): API p95 < 300 ms and p99 < 800 ms for ordinary reads; attendance record server time p95 < 150 ms and the UI confirms instantly (optimistic, local-first); app cold start < 2.5 s on a mid-range Android phone; error rate < 0.1%; release APK/AAB size budget documented.

Rules:
- Design every query with an index and check it with `EXPLAIN (ANALYZE, BUFFERS)` at realistic volume (seed 500 centers, 50k students, 5M attendance rows). No sequential scans on hot tables. Keep `docs/PERF_BASELINE.md` updated.
- Keyset (cursor) pagination for every list; hard caps on page size; never `select *`; select only needed columns; no N+1 (use RPCs or views returning exactly what a screen needs).
- Dashboards and reports read from rollup tables (`center_daily_stats`, `teacher_monthly_stats`, etc.) maintained incrementally or by `pg_cron`, not from raw scans. Closed periods are frozen snapshots.
- Heavy or slow work (weekly guardian reports, WhatsApp sends, PDF batches, month close, billing) runs in background queues (outbox table with `FOR UPDATE SKIP LOCKED`, batch workers, retries with backoff, dead-letter), never inside a user request.
- Use the connection pooler in transaction mode; keep functions short; set `statement_timeout` and `idle_in_transaction_session_timeout` per role; size the database compute for the target and document it; consider a read replica for reports.
- Tune autovacuum for hot tables; archive or partition old data; check `pg_stat_statements` regularly.
- Flutter performance: `const` widgets, `ListView.builder`/slivers, narrow Riverpod `select`, no heavy work on the UI thread (use isolates for big JSON/PDF/CSV), image caching and right-sized images, deferred loading where useful, local cache for catalogs so screens open instantly.
- Load testing: write k6 scenarios in `loadtest/` that simulate realistic mixes (logins, today's roster, attendance bursts, student home, dashboards, reports). Run them in staging against the 3× target before each release and record results.
- Observability: Sentry for the app and Edge Functions, structured logs with request ids, dashboards and alerts for error rate, p95 latency, DB CPU/connections, queue lag, failed logins, and WhatsApp failures.

## 9. Money and accounting rules

- Currency EGP; integer minor units. No floating point anywhere.
- Subscription models: (1) **Package** — fixed price for a set of subjects and a validity period; (2) **Subject** — independent per-subject subscription, for example a bundle of N sessions (or monthly); (3) **Per-session** — the student pays for each session attended.
- Attendance consumption priority (deterministic, documented in `docs/ASSUMPTIONS.md`): active package covering the subject, then active subject subscription with sessions left, then per-session charge. The scan screen shows the result immediately (subscribed / N sessions left / must pay X) and offers one-tap payment collection.
- Every payment creates an immutable receipt with a gapless per-center sequence number (use a locked counter row), the staff member who collected it, the method (cash / wallet / bank / other), and links to the student and subscription. Voids and refunds are reversing entries with a mandatory reason and permission.
- **Revenue allocation:** when a payment is collected, immutable `revenue_allocations` rows are written: for a package, the center defines at package creation how the price splits across its subjects (percentages that must total 100%); each allocation row records subject, teacher, gross amount, teacher share, center share, and the agreement version used. Teacher dues = sum of teacher shares in the period minus payouts. Voids create negative allocations. Default is cash-basis (recognized on the payment date); keep the strategy behind an interface so accrual per attended session can be added later.
- Teacher agreements are versioned and effective-dated. Changing terms never rewrites history; the teacher is notified and can view his terms.
- **"احسبلي" report** (owner for any teacher, teacher for himself): for a chosen period (default current month) returns: students on packages, students on subject subscriptions, students paying per session, total attendance count, total collected, teacher dues, center dues, unpaid amounts. Open periods are computed live from indexed, partition-pruned queries; closed periods read frozen snapshots. Add drill-down per subject.
- Monthly close freezes snapshots and teacher dues. Payouts to teachers are recorded as cashbox expenses linked to the teacher.
- **Cashbox:** daily income (from payments) and expenses, cash vs electronic tracked separately, end-of-day close with opening balance, expected vs counted cash and the difference. Closed days are immutable; corrections are new dated entries. Every entry shows the responsible staff member. Daily and monthly financial reports.
- **Platform billing (Admin):** each month the center is billed per **active subject subscription per student**: a student in 6 subjects counts 6; the same (student, subject) pair counts at most once per month (enforced by a unique key). Discount tiers for big centers; AI messages/calls are separately metered paid add-ons. Month close snapshots usage and produces an immutable invoice.

## 10. Offline attendance (must work without internet)

- Local encrypted database caches: today's sessions, rosters for the relevant sessions, and subscription summaries needed to show the scan result.
- Each attendance action creates a local event with a client-generated UUID (idempotency key), then syncs in batches through one RPC that upserts with `on conflict do nothing` and returns a per-event result (accepted, duplicate, rejected-with-reason). The same student can never be recorded twice for the same session (unique constraint).
- Server is the source of truth for subscription consumption: the offline UI shows an optimistic result and the server confirms or corrects it at sync. Show a clear "pending sync" state and a sync-conflict screen when the server rejects something.
- Sync triggers: app foreground, connectivity restored, periodic background task. Retries with backoff. No data loss on app kill.

## 11. UX, language and design rules

- Arabic first, full RTL, with the localization system ready for English (`app_ar.arb` primary, `app_en.arb` secondary). Friendly clear Arabic copy (Egyptian-user friendly). Western digits by default (setting to switch), Cairo-timezone dates.
- Fonts bundled with the app (Cairo or IBM Plex Sans Arabic), never fetched at runtime. Light theme first; keep tokens ready for dark.
- Accessible: 48dp touch targets, contrast ≥ 4.5:1, supports system text scaling, screen-reader labels, no information by color alone.
- Designed for low-end Android phones and weak networks: skeleton loaders, optimistic UI, graceful empty/error/offline states, retry actions.
- Role-based home screens; destructive or financial actions need confirmation and show exactly what will happen.
- Scanner screens must be fast: continuous scanning mode, haptic + sound feedback, clear green/red result banner.

## 12. Testing, CI/CD and release

- Tests: unit (domain/use-cases, money math, allocation, subscription consumption), widget tests, golden tests for key screens, integration tests for critical flows (login per role, attendance offline→online, payment→receipt→allocation, invitation accept, password change/reset), pgTAP for schema/RLS, Edge Function contract tests, k6 load tests.
- Coverage gate for domain and financial logic (target ≥ 90%); every bug fix gets a regression test.
- GitHub Actions: format, analyze, test, build (per flavor), migration apply-from-scratch, `supabase test db`, secret scan, dependency audit, SAST. Protected main branch, PR reviews by you (self-review checklist in `docs/PR_CHECKLIST.md`).
- Releases: staging first, smoke test, then prod. Versioned migrations only (never edit an applied migration). Feature flags (table `feature_flags` per center and global) for WhatsApp, AI calls, and other add-ons. Store-readiness: privacy policy and terms placeholders, data-safety/privacy labels, account-deletion request path, app icons/splash from branding config.

## 13. Out of scope now (prepare, do not build)

- **AI phone calls:** only database tables (consent, call jobs, summaries, usage metering), a `VoiceCallProvider` interface, and a feature flag that is OFF. No calling code. Any future calling needs recorded guardian consent.
- **Guardian app account:** reserve the `guardian` role and keep guardian contacts in their own table. No guardian login yet.
- **Online payment gateway:** payments are recorded manually now. Keep a `payment_method` enum and a provider-agnostic payment interface so Paymob/Fawry can be added later.

## 14. Default business rules to use unless the owner decides otherwise (record in `docs/ASSUMPTIONS.md`)

1. Revenue is recognized on the payment date (cash basis); package revenue is split by the percentages the center sets per package.
2. A package subscription counts for platform billing once per covered subject per month it overlaps; a subject subscription counts once per month it overlaps; a per-session student counts for a (student, subject) in a month only if he attended at least one session of that subject in that month.
3. A subject bundle (for example 5 sessions) expires on session exhaustion or at its end date, whichever comes first; a package expires at its end date.
4. "Subscription ending" alert: ≤ 2 sessions left or ≤ 5 days to expiry (configurable per center).
5. Teachers may record attendance for their own sessions only if the center enables it (default ON).
6. Teacher notes are private to teacher+center by default; the teacher can mark a note as "include in guardian report" or "visible to student".
7. Guardian WhatsApp messages are sent only with recorded consent, using approved Arabic message templates through the official WhatsApp Business Cloud API; opt-out is honored immediately.
8. Activation code for student first login is required by default (center can disable it, with a warning).
9. Weekly guardian report: default Friday 18:00 Cairo time, configurable per center.
10. Receipts are numbered per center per year as `<year>-<sequence>`.

When all phases are done the system must satisfy every requirement in sections 4–10 under the load test, not just on paper.
