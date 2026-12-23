# Architecture Decision Records

Short ADRs for every non-obvious technical choice. Newest at the bottom. Format: context → decision → consequences.

## ADR-0001 — Monorepo layout (2026-12-21)
**Context:** One small team, one app, one backend; changes often span both.
**Decision:** Single repo with `app/`, `supabase/`, `docs/`, `loadtest/`, `.github/workflows/` as defined in CLAUDE.md §3.
**Consequences:** One CI pipeline; schema and client change in the same PR.

## ADR-0002 — Pinned tool versions (2026-12-21)
**Context:** CLAUDE.md requires the latest stable tooling.
**Decision:** Flutter 3.50.3 stable (Dart 3.14.3), Supabase CLI 3.7.0, Deno 2.9.9, Postgres version as set by the Supabase CLI in `supabase/config.toml`. CI pins the same versions. A version bump is a dedicated commit that updates this ADR.
**Consequences:** Reproducible builds; upgrades are deliberate.

## ADR-0003 — Environment config via `--dart-define-from-file` (2026-12-21)
**Context:** Need dev/staging/prod without secrets in git.
**Decision:** Each environment has `app/env/<env>.env.json` (git-ignored; template `app/env/example.env.json`). Values read with `String.fromEnvironment` in `AppEnv`. Only public values (Supabase URL, publishable key, Sentry DSN) are allowed.
**Consequences:** No runtime config fetch; no `.env` asset bundled into the binary as a file.

## ADR-0004 — Flavors: separate entrypoints, admin code isolated (2026-12-21)
**Context:** Admin screens must never ship in the public app (CLAUDE.md §3).
**Decision:** `lib/main_public.dart` and `lib/main_admin.dart`. Admin features live under `lib/features/admin/` and are imported ONLY from `main_admin.dart`. A test (`test/architecture/admin_isolation_test.dart`) fails if any non-admin file imports admin code. Android product flavors `public` and `admin` set app id suffix and display name. iOS schemes/xcconfigs are added in the phase that first builds for iOS (needs macOS); recorded in PROGRESS.
**Consequences:** Tree-shaking guarantees admin code is absent from the public binary.

## ADR-0005 — No certificate pinning for now (2026-12-21)
**Context:** CLAUDE.md §7 allows pinning only with a safe rotation strategy and kill switch.
**Decision:** Pinning is OFF. Rely on platform TLS (1.2+), cleartext blocked, ATS/network security config. Revisit before public launch.
**Consequences:** No risk of bricking clients on certificate rotation; MITM protection relies on the OS trust store.

## ADR-0006 — Lockdown of default Postgres privileges (2026-12-21)
**Context:** Supabase grants `anon`/`authenticated` broad default privileges on `public`.
**Decision:** Baseline migration revokes all default privileges on tables, sequences and functions in `public` from `anon`, `authenticated` and `public`; every later table must grant explicitly. Helper functions go in schema `private` (not exposed by the API). pgTAP guard tests fail if any table lacks forced RLS or `anon` holds any privilege.
**Consequences:** Default deny at both the GRANT and RLS layers.

## ADR-0007 — `material_ui` package instead of `package:flutter/material.dart` (2026-12-21)
**Context:** Since Flutter 3.47, `package:flutter/material.dart` is deprecated; Material lives in the official `material_ui` package.
**Decision:** Import `package:material_ui/material_ui.dart` everywhere. An architecture test blocks the deprecated import.
**Consequences:** No deprecated APIs; Material updates arrive through pub.

## ADR-0008 — Bundled font: IBM Plex Sans Arabic, static weights (2026-12-21)
**Context:** CLAUDE.md §11 allows Cairo or IBM Plex Sans Arabic, bundled. Cairo is published only as a variable font, which needs extra `FontVariation` handling for weights.
**Decision:** Bundle IBM Plex Sans Arabic static files (400/500/600/700) under `app/assets/fonts/` with its OFL licence. No runtime font fetching.
**Consequences:** About 1 MB of fonts in the binary; predictable weights on every device.

## ADR-0009 — Public Auth signup disabled; all accounts created server-side (2026-12-21)
**Context:** Admin, center, staff and student accounts are created by others; teacher signup needs CAPTCHA, rate limits, username → synthetic email mapping and a Teacher ID.
**Decision:** `auth.enable_signup = false`. Every account is created by an Edge Function using the secret key after validation (teacher self-signup included). Access tokens last 15 minutes (`jwt_expiry = 900`) with refresh-token rotation; TOTP MFA enabled for the Admin's AAL2 requirement; minimum password length 8.
**Consequences:** No client can create auth users directly; the login/signup Edge Functions are the single entry point (CLAUDE.md §6).

## ADR-0010 — Smaller API surface (2026-12-21)
**Context:** Default deny and hard caps (CLAUDE.md §7, §8).
**Decision:** PostgREST exposes only `public` (GraphQL schema not exposed); `max_rows = 200` as a server-side cap on any list; Realtime and Storage vector buckets disabled until a phase needs them; storage upload limit 10 MiB.
**Consequences:** Features that need Realtime or GraphQL must enable them in a dedicated, reviewed change.

## ADR-0011 — Arabic locale `ar` (not `ar_EG`) for Western digits (2026-12-21)
**Context:** CLAUDE.md §11 wants Western digits by default with a setting to switch.
**Decision:** The app locale is `ar`; money formatting is done by `Money.format`, which uses Western digits unless `easternArabicDigits` is true. The user setting is wired in a later phase.
**Consequences:** Consistent digits across Material widgets and our own formatting.

## ADR-0012 — Dart 3.14 `new` constructor syntax (2026-12-21)
**Context:** The `unnecessary_type_name_in_constructor` lint (very_good_analysis 11) prefers `const new(...)` over repeating the class name.
**Decision:** Follow the lint; `dart fix --apply` keeps code consistent.
**Consequences:** Code requires Dart ≥ 3.14 (already pinned).

## ADR-0013 — Access token claims are routing hints only (2026-12-21)
**Context:** CLAUDE.md §4 suggests reading role and center from JWT claims set by a Custom Access Token Hook.
**Decision:** `private.custom_access_token_hook` adds `app_role`, `must_change_password` and (for owner/staff/student) `center_id`. The app uses them only to route. RLS and RPCs never trust them: they check membership through `SECURITY DEFINER` helpers that also exclude suspended centers and disabled accounts. Admin checks also require `aal = aal2` from the token.
**Consequences:** A stale token (up to 15 minutes) cannot grant access that was revoked; suspension and disabling take effect immediately.

## ADR-0014 — Peppered synthetic login emails (2026-12-21)
**Context:** Logins are usernames or center code + student number, mapped to synthetic emails (CLAUDE.md §6). If the mapping were guessable, anyone could call the Auth password endpoint directly and skip the wrapper's rate limits and audit.
**Decision:** Email = first 40 hex chars of HMAC-SHA256(`IDENTITY_PEPPER`, `login:u:<username>` or `login:s:<center_id>:<number>`) at `accounts.invalid` (reserved TLD, never deliverable). The pepper is an Edge Function secret per environment.
**Consequences:** The pepper must never change once accounts exist (it would orphan every login); it is part of the backup/restore runbook.

## ADR-0015 — Edge Functions authorize in code; `verify_jwt` off (2026-12-21)
**Context:** CLAUDE.md §7 asks for `verify_jwt` on. The gateway's check understands only legacy JWT secrets, not the new asymmetric signing keys and publishable/secret API keys we use.
**Decision:** `verify_jwt = false` for our functions; every function that needs a user calls `requireUser()` (`auth.getClaims`, verified against the project JWKS) and checks role/AAL itself. Unauthenticated functions (login, signup, activation) are rate-limited per IP. `@supabase/supabase-js` pinned to 2.120.1 (Deno's 24 h minimum-dependency-age policy blocked the newest).
**Consequences:** Same security, enforced in code and covered by the contract test (requests without a token get 401).

## ADR-0016 — App sessions in secure storage; sign-in only through functions (2026-12-21)
**Context:** Tokens must live only in Keystore/Keychain (CLAUDE.md §7); every login must go through the wrapper.
**Decision:** `supabase_flutter` uses a custom `LocalStorage` backed by `flutter_secure_storage`. The app installs sessions returned by the Edge Functions with `auth.setSession`; it never calls the password grant itself. The router decides screens from the token claims (ADR-0013); the admin router additionally requires AAL2. `qr_flutter` shows the TOTP enrollment QR.
**Consequences:** Every environment needs a backend URL and publishable key at build time (`AppEnv.validate`).

## ADR-0017 — Local mode decided by the Supabase URL (2026-12-21)
**Context:** The functions relax two rules in local development: a built-in pepper and no CAPTCHA. Before, a missing or unknown `APP_ENV` meant `local`, so a hosted project deployed without `APP_ENV` would have run with both protections off.
**Decision:** `appEnv()` returns `local` only when `SUPABASE_URL` points at a local stack (`kong`, `localhost`, `127.0.0.1`, `host.docker.internal`). On any other URL, `APP_ENV` may say `dev` or `staging`; anything else, including missing, is `prod`.
**Consequences:** A misconfigured hosted project fails closed (no pepper → 500, no CAPTCHA secret → signup refused). Unit test covers it.

## ADR-0018 — Hosted deploys through the Supabase MCP connector (2026-12-21)
**Context:** The development sandbox cannot reach `api.supabase.com`, so `supabase db push` and `supabase functions deploy` are not available there.
**Decision:** Migrations are applied with the connector's `apply_migration`, using each file's exact content, then the stored version is set to the file's timestamp so `supabase migration list` matches the repo. Functions are deployed with the connector, uploading `deno.json`, the entrypoint and the `_shared` files they import. Steps are in RUNBOOK.
**Consequences:** Same artifacts as the CLI; a CI deploy job with a Supabase access token can replace this later. The advisor finding 0029 (signed-in users may execute five `SECURITY DEFINER` RPCs) is accepted by design: each RPC re-checks membership, permission and AAL inside.

## ADR-0019 — Table names kept from Phase 1 (2026-12-22)
**Context:** The phase prompts name some tables differently from the schema already deployed.
**Decision:** Keep ours: `app_users` → `accounts`; `center_staff` and `center_teachers` → `center_members` (role column) with `staff_permissions`; `login_attempts` → `private.rate_limits` plus `audit_log`.
**Consequences:** One membership table and one set of RLS helpers; read the prompts with this mapping.

## ADR-0020 — Versioned commercial terms (2026-12-22)
**Context:** Old subscriptions keep their price, and changing a teacher's terms must never rewrite history (CLAUDE.md §9).
**Decision:** Prices (`subject_prices`) and package terms (`package_versions` + `package_subjects`) are rows that can only be closed (`valid_to`), never edited; `teacher_agreements` and `guardian_consents` are append-only. Triggers enforce this even for the table owner, now also on `audit_log`. The package split is checked at commit by a deferred constraint trigger. Tenant children reference `(center_id, id)` composite keys.
**Consequences:** Money rows can point at the exact terms they used. Retention or erasure of these tables needs a dedicated audited job that disables the trigger.

## ADR-0021 — Staff cannot see proposed shares; invite outcomes are returned (2026-12-22)
**Context:** Staff with `teachers.invite` may invite but not see or set revenue shares. RLS hides rows, not columns.
**Decision:** Proposed terms live in `teacher_invitation_terms`, readable by the owner and the invited teacher only. `invite_teacher` returns `not_found`, `already_member`, `already_invited`, `rate_limited` or `invited` instead of raising, because raising would roll back the rate-limit counter and allow unlimited guessing of Teacher IDs.
**Consequences:** The app switches on `outcome`.

## ADR-0022 — Money ledger design (2026-12-22)
**Context:** Payments, teacher shares and the cashbox must reconcile exactly and never be rewritten.
**Decision:**
- One `subscriptions` table for all models; a per-session purchase is a one-session subscription, so debts live in one place. It keeps the exact price row or package version sold.
- Voids and refunds are negative `payments` rows. The receipt number is a column of `payments`; there is no separate `receipts` table because it would hold nothing else.
- `revenue_allocations` rows always satisfy gross = teacher + center + pending. Rounding uses the largest-remainder method.
- A deferred trigger refuses to commit a payment that differs from its allocations or its cashbox entry.
- `payments` is not partitioned: about 2 million rows a year at the target size, and partitioning would break the unique receipt and request keys. Revisit with the perf baseline.
- Every money RPC takes a `request_id`, so a retry never charges twice.
**Consequences:** Accrual accounting later replaces only `allocate_payment`. Month close and teacher snapshots come with accounting (roadmap step 13), day close with the cashbox (step 15).

## ADR-0023 — No API role may rewrite history (2026-12-22)
**Context:** `service_role` had default UPDATE/DELETE/TRUNCATE grants, and TRUNCATE skips row triggers.
**Decision:** Revoke them on every append-only table, including `audit_log`; `service_role` also cannot insert into the money tables.
**Consequences:** A new append-only table must do the same; `040_money.test.sql` lists them.

## ADR-0024 — Attendance, outbox and billing tables (2026-12-22)
**Context:** Last part of the Phase 1 schema. Partitioned tables cannot hold a unique key without the partition column.
**Decision:**
- `attendance` is partitioned by session date. A foreign key to `class_sessions (center_id, id, business_date, subject_id)` pins the date, so the unique key means "once per session"; `id` is the client's event id. A session with attendance cannot move to another day.
- What paid for an attendance (`coverage`, `subscription_id`) is not readable through the API, because teachers read the table and must not see finance.
- `notification_outbox` is partitioned by creation month; "never send twice" is a unique key in `private.outbox_dedupe`. It holds no phone number and no text.
- A finished month is closed by one `monthly_closings` row, after which its `teacher_monthly_stats` are frozen. There is no `teacher_settlements` table: frozen stats plus payout entries in the cashbox say the same.
- Invoice paid/overdue status is derived from append-only payments; invoices never change. `usage_snapshots` is `billing_usage`, `discount_tiers` is `platform_plan_tiers`.
- AI-call consent reuses `guardian_consents` (channel `ai_call`) instead of a separate table.
- RPCs whose logic is not built yet check authorization and input, then answer 501.
**Consequences:** Writing RPCs come with each module; until then these tables are read-only for clients.

## ADR-0025 — Device protections and error reports in the app (2026-12-22)
**Context:** CLAUDE.md §6 and §7 ask for an idle lock, screenshot blocking, root checks, forced logout, CAPTCHA and error reports without personal data.
**Decision:**
- Screenshot blocking and root checks are a small method channel in `MainActivity.kt` instead of plugins: little code, no extra dependency with deep device access. They are heuristics; the server never trusts them.
- Every password field blocks screenshots while on screen, and the whole admin app always does. New screens with finance or student data wrap themselves in `SecureScreen`.
- The idle lock hides the app instead of leaving the screen, so a half-filled form survives. Its last-activity time is in the keystore; a missing record or a clock set back locks.
- Forced logout: the app asks the server whether its session still exists at start and each time it returns to the front. In between, a revoked session dies with its access token (15 minutes at most).
- Turnstile runs in a web view limited to its own page and `challenges.cloudflare.com`. A build for a hosted project without a site key refuses to start, and so does prod with a Cloudflare test key.
- `AppLog` accepts only fixed event names and short codes, no free text. Sentry removes user, request, breadcrumbs, device name and exception messages; with an empty DSN it is off.
**Consequences:** Crash reports show the type and place of an error, not its message. Crashes in Android's own code are reported by Sentry's native part and do not pass the Dart filter; review them before launch (step 19). iOS has no screenshot blocking or jailbreak check yet (P0-1).

## ADR-0026 — Admin module (2026-12-22)
**Context:** The owner decided that the platform admin reads all data of every center (A39) and must manage centers, accounts and prices from his own app.
**Decision:**
- Student data reaches the admin only through read-only `admin_*` RPCs that check AAL2 and write an audit row. RLS on those tables stays closed to him, so a query outside the RPCs still returns nothing.
- "From next month" needs no scheduling: price versions and center plans keep their creation time, and the month close asks which one was in force when the month began.
- Suspension deletes the auth sessions of the center's owner, staff and students. RLS already returns nothing for a suspended center, so an access token still alive (15 minutes at most) is useless. `students_select` was tightened for this: a student used to read his own row until the token expired.
- `admin-bootstrap` creates the first admin of a hosted project from two temporary dashboard secrets, because the owner works from a phone and the secret key must not leave the dashboard. It takes no input, refuses once an admin exists and forces a new password at first login. It is replaced by a stub right after use.
- The admin repository is injected from `main_admin.dart`, so shared startup code never imports admin code.
- The repository is public, so test APKs are built by hand (`dev-apk.yml`) and encrypted to a one-time key.
**Consequences:** New center data that the admin should see must be added to an `admin_*` RPC. Feature-flag switches come with the features they control (steps 17 and 18).

## ADR-0027 — Center setup screens (2026-12-22)
**Context:** Step 8 gives owners, staff and teachers their first working screens over the existing catalog and teacher RPCs.
**Decision:**
- Three features (`centers`, `catalog`, `teachers`), each with its own repository interface, injected from `main_public.dart`. Generic widgets moved from the admin feature to `core/widgets/`.
- Lists are read straight from the tables under RLS in one request with embedded rows; every change except center settings goes through an RPC. The app hides what a user may not do by reading his permissions; the server refuses it anyway.
- `accounts.disabled_by` records who locked an account, so an owner cannot undo a platform lock.
- The timetable is a plan, not history: slots are deleted, not versioned, and an archived subject loses its slots.
- Numeric fields accept Arabic digits and turn them into 0-9 while typing.
**Consequences:** The app picks the share to display from the agreement list; amounts paid are always computed by the server. Sessions are created from the timetable in step 10.

## ADR-0028 — Students, cards and scanning (2026-12-22)
**Context:** Step 9 registers students, prints their cards and lets owners, staff and teachers open a student by scanning (A42).
**Decision:**
- The QR holds `CP1.` and a random 16-character token (80 bits), not the student number: a number can be guessed, a token cannot, and it can be replaced when a card is lost. A short code makes large QR squares, which are read from further away.
- `student_by_card` answers only for a student the caller may see and returns name, number and grade. An unknown card and another center's card look the same.
- Search has no trigram index. It is always limited to one center, and scanning the largest one (2,000 students) takes 2 to 3 ms; an index would slow down every write.
- The PDF is built on the phone in a separate isolate with the bundled font. Activation codes are never stored on the server or written to logs; they exist on the new card only.
- Excel files are read with `archive` and `xml` (small, maintained) because the `excel` package no longer fits our dependencies. The app checks rows with the server's rules before sending; the server checks them again.
- Rows are sent in chunks of 100. The id of an imported student is derived from the center and the row, so a lost answer is solved by sending the chunk again.
- `mobile_scanner` ships its barcode model inside the app: it works offline and without Google services, at the price of a larger app.
**Consequences:** Attendance (step 10), payments (12) and grades (14) reuse `ScanScreen` with their own action after the scan.

## ADR-0029 — Online attendance (2026-12-22)
**Context:** Step 10 turns the timetable into sessions and records attendance by card, number or list.
**Decision:**
- Sessions are created when somebody opens a day, not by a nightly job: a center nobody opens costs nothing, and a timetable changed in the morning counts the same day. A unique key makes two simultaneous openings safe.
- A scan is one call. `record_attendance` finds the student, takes the student lock, picks what covers the session, records it and, if asked, collects the cash. The answer holds all the screen shows. Every money and attendance path takes its locks in the same order, so parallel scans and payments cannot deadlock.
- The event id is made on the phone and kept for a retry, so a lost answer never records or charges twice.
- The attendance row itself says who recorded it, when and how. Only corrections and session changes also go to `audit_log`; a second row per scan would double the writes of the hottest path.
- The answer depends on the caller: amounts only with `payments.collect`, and none for a teacher.
- Absence and "subscription ending" alerts are not written to the outbox yet. Without a sender they would pile up and be sent late; they come with WhatsApp in step 17.
- `share_plus` hands files to other apps. CSV cells that look like formulas are quoted, because names come from people.
- The scan tones are made by Android's `ToneGenerator` through a small channel; no sound package is needed. iOS gets haptics only for now.
**Consequences:** `sync_attendance` (step 11) must use the same private helpers, so offline and online records follow the same rules.

## ADR-0030 — Attendance without internet (2026-12-22)
**Context:** CLAUDE.md §10: attendance must work offline, lose nothing when the app is killed, and never count a student twice.
**Decision:**
- One encrypted SQLite file, opened with `sqlite3`. `sqlcipher_flutter_libs` is end-of-life; `sqlite3` now bundles SQLite3MultipleCiphers, used here with the SQLCipher 4 format. The key is random and lives in Keystore/Keychain. If the library cannot encrypt, the app keeps nothing on the phone and works online only.
- No `drift`: two small tables (server answers as JSON, waiting records) do not justify generated code.
- `offline_pack` returns the sessions of two days with their students in one call. Cards are sent as hashes, so a stolen phone cannot print cards, and a teacher's pack has no money or subscription details.
- The app always asks the server first, for at most 4 seconds when the phone can answer itself, and then skips the network for 15 seconds. An outbox-only design would give up the server's fresh answer in the normal, connected case.
- Every record keeps its event id from the first attempt to the last. `sync_attendance` answers per event, runs each one in its own subtransaction and uses the same `private.record_one` as an online scan. It locks sessions, students, subscriptions and the receipt counter in this order for the whole batch, so phones, desk and payments cannot deadlock (tested in CI).
- A record that may have reached the server is taken back only by the server. A record that holds cash is never taken back on the phone.
- Sending: after any successful request, when the app comes to the front, on a timer with growing pauses, and by a WorkManager task that waits for a network. If the app is running, the task asks it to sync; otherwise it syncs itself. Two processes refreshing one token would fight; two sending the same events are harmless.
- `connectivity_plus` is not used: a connected Wi-Fi says nothing about internet. The answer of a request does.
- Cached answers are deleted on sign-out. Waiting records stay encrypted for their user, after a warning.
**Consequences:** Sessions of tomorrow exist a day early, so removing a timetable slot also removes its untouched future sessions, and a new teacher takes over planned ones. iOS background sync is part of P0-1.

## ADR-0031 — Subscriptions and payments on screen (2026-12-22)
**Context:** Step 4 built the money functions. The screens need lists, one payment for several debts, and the owner's rule for sessions attended on credit (A68).
**Decision:**
- `sell_subscription` keeps its signature and covers the sessions itself, in the same transaction. The attendance row moves to the new subscription; the per-session one is cancelled, never deleted. The app shows the effect before the sale with the same rule in pure Dart; the server decides.
- `sell_subscription` and `collect_dues` lock the student row first, then subscriptions oldest first, then the receipt counter. This is the order of a scan, so desk and door cannot deadlock (1,200 mixed transactions in CI).
- `collect_dues` derives one request id per subscription from the caller's id, so a retry returns the first receipts and never pays twice. The app makes one id per dialog.
- What the screens read comes from functions (`student_account`, `receipts`, `receipt_details`, `students_owing`, `renewals`), not from tables: students cannot read package terms, and staff names and reasons stay with staff.
- `receipt_details` computes what was left as of that receipt, so printing an old one again gives the same paper.
- The PDF is built from ready texts in a separate isolate; the screen shows the same texts.
**Consequences:** `renewals` is the heaviest money query (84 ms in the largest center of the test data). If centers grow past that, move it to the daily rollup of step 16.

## ADR-0032 — Teacher accounting (2026-12-22)
**Context:** "احسبلي" must be exact, fast for large centers, and must never show a teacher more than his own share (A74).
**Decision:**
- Every figure is a sum of `revenue_allocations` and `cashbox_transactions`. Shares are fixed when money is allocated (ADR-0022), so a later agreement change touches nothing already collected.
- A close freezes the month per teacher and per subject and locks its dates. A balance is the frozen months plus the ledger after them.
- Months close without gaps, oldest first. The nightly job closes each center in its own transaction, so one failure does not stop the others; it is logged in `private.job_problems`.
- A second nightly job compares the frozen rows and rollups with the raw ledger and logs any difference. It never corrects by itself.
- `pay_teacher` locks the teacher's row in the center before reading the balance, and uses one request id per dialog. The payout is a cashbox row, so the cashbox (step 15) needs nothing new.
- The teacher reads through functions only; the policy that let him select `teacher_monthly_stats` is gone, because its rows hold the center's part.
**Consequences:** A closed month cannot be corrected, only followed by a reversal in the open month.

## ADR-0033 — Exams and grades (2026-12-22)
**Context:** A teacher enters a hundred papers in one go, often on bad internet. Students may see their own grade and rank only (A82), and a published grade must not change silently (A83).
**Decision:**
- Students no longer select `exams`, `exam_results` or `teacher_notes`. `student_exams` and `student_notes` return exactly what they may see; the average is left out on the server.
- Every change of an entered grade writes a row in `exam_grade_changes` from a trigger, so no path can skip it. The table is append-only.
- `save_grades` takes up to 500 grades, all or nothing, and repeating it changes nothing. The app makes exam and note ids, so a retry never makes a second one.
- Typing never waits: `GradeQueue` collects grades for a second and sends up to 100. Without internet it keeps them and tries again; the screen shows how many are not saved and warns before leaving. When the server refuses a batch, the app sends them one by one and names the refused student.
- The app computes ranks and totals of the open sheet from what it holds, so entering 100 grades loads the sheet once.
- The chart is `fl_chart` in percent of each exam's maximum, one subject at a time, without animation. The list under it holds every value. A missed exam is left out, not drawn as zero.
**Consequences:** Unsaved grades live in memory only. The app sends them when it goes to the background, but a phone that dies offline loses them; the paper is still there.

## ADR-0034 — Cashbox (2026-12-22)
**Context:** End-of-day math must be exact while other phones collect money, closed days must not change, and reports over a year must stay fast.
**Decision:**
- Every entry takes a shared lock per center and a close takes it alone, so an entry is either in the close or dated the next day (600 mixed transactions in CI).
- The app sends the expected cash it showed. If it is no longer right the close is refused, so nobody signs for a figure he did not see.
- `cashbox_days` rows are never edited. Reopening first copies the row to `cashbox_reopenings`; the trigger allows the delete only then.
- `cashbox_daily_stats` is written by a statement trigger in the transaction of the entry. Payments of a center already queue on the receipt counter, so it adds no new waiting. Reports read only this table. The nightly check compares it with the ledger and recomputes every close.
**Consequences:** The first close of a center that never closed reads its whole ledger (10 ms for a month of data).

## ADR-0035 — Dashboards: rollups for past days, live for the last two (2026-12-22)
**Context:** Dashboards must read rollups, but a counter row per center and day would make every scan at the door wait for the one before it.
**Decision:**
- `subject_daily_stats` and `center_daily_stats` hold the days before yesterday. A nightly job counts the last four days of every center; today and yesterday are counted live from the sessions of those two days.
- A statement trigger marks an older day that changes (late phone, correction, cancelled session). A job counts marked days again every five minutes. The mark takes a row lock, so the job never runs past an open transaction.
- Money comes from `cashbox_daily_stats`, exact at every moment; the planned money columns of `center_daily_stats` were dropped before any use.
- One RPC per home. The app shows the answer kept in the encrypted store first, then the fresh one, and says when figures are old. Only the last period looked at is kept.
- The renewals list became one set-based query (8 times fewer pages read), shared by the screen, the dashboard and later the reminders.
**Consequences:** A correction older than yesterday reaches the dashboard within five minutes.

## ADR-0036 — Guardian messages: a queue in the database, a small sender (2026-12-23)
**Context:** 20,000 weekly reports leave in the same hour. None may go to somebody who did not agree, and none twice, also when a worker dies half way.
**Decision:**
- The database decides everything: who, what, when, whether it may still leave, and the price. The Edge Function `whatsapp-worker` only passes on what `svc_outbox_claim` hands it and reports back. Several can run at once (`for update skip locked`, a center's rate row is locked, 300 messages a minute per center).
- A key per message (`kind : session, subscription or period : student : guardian`) in an unpartitioned table makes queuing it twice impossible.
- WhatsApp has no idempotency key. So a message without a clear answer (connection lost, a gateway error without Meta's own code, a worker killed) is marked "unknown result" and is only repeated by a person. We prefer a missing report to a double one. Our id travels with the message, so its delivery notice still finds it.
- `pg_cron` queues every five minutes and wakes the worker every minute through `pg_net`, only when something waits. The call carries a key made by the database in Vault; the function has the secret key of the project but the claim is refused without that worker key.
- The webhook trusts nothing before Meta's signature over the raw body is checked. It reads delivery states and "stop"; nothing else is stored.
- Texts are templates in `message_templates`; the values are cleaned and cut in SQL to WhatsApp's limits, so preview and message are the same code.
- `VoiceCallProvider` is an interface only. The consent for calls shows only while the `ai_calls` flag is on, and no function can switch that on (CLAUDE.md §13).
**Consequences:** `supabase/scripts/test-whatsapp.sh` proves it in CI with a stand-in for Meta. The Graph API version is a setting (`WHATSAPP_API_VERSION`) and must be checked against Meta's changelog before the first real message.

## ADR-0037 — Platform billing: count, freeze, then never touch (2026-12-23)
**Context:** Invoices must agree with the raw data, survive a job that runs twice, and never change afterwards.
**Decision:**
- One function, `private.center_usage`, says which (student, subject) pairs count. The running month, the admin's usage list and the month close all use it, so an estimate and an invoice cannot disagree on the rule.
- Closing a month writes the pairs to `billing_usage` and the invoice in one transaction, under one lock for the whole platform so the numbers have no gaps. A second run returns the invoice that is there. Months close oldest first; a trigger refuses usage for a billed month.
- `platform_invoices` keeps amounts, the plan version and the discount, all immutable. Paid, overdue and past the days of grace are computed from the payments and the due day, never stored.
- The same nightly job counts the frozen pairs and works out the amounts again for the last three months, and reports a difference to the admin's list of problems.
- Billing runs on Cairo time for every center, whatever its own time zone.
- The invoice PDF uses the shared table export and the receipt uses the 80 mm paper of the centers' receipts, so there is no third layout to maintain.
**Consequences:** 500 centers with 144,000 pairs close in 9 seconds. A mistake on an invoice is settled by hand, not by editing it.

## ADR-0038 — Visual identity: one logo image per language, no new package (2026-12-23)
**Context:** The owner chose a green and gold identity whose symbol is the shadda of the name drawn as a check mark. The name may still change before launch.
**Decision:**
- The logo is a PNG in four densities (about 120 KB of files for both languages), not an SVG: no extra package to load and keep up to date. Its path comes from `AppBranding`, and it reads out the welcome line for screen readers.
- The launcher icon is an Android vector (adaptive and themed) with PNG copies for old versions. The admin app reuses the same files and only swaps two colors.
- With a green brand, "already recorded" and "upcoming" moved to a blue `info` token and warnings to a dark amber one, so no state shares a color with success.
- The two chart colors are their own tokens, checked together for color blindness.
**Consequences:** A rename needs new images (`docs/RENAME.md`). Colors still change in one file, apart from the native copies listed in `docs/BRAND.md`.

## ADR-0039 — Billing dates are data, not code (2026-12-23)
**Context:** The owner wants to move the day of issue, the time to pay and the days before locking, and to give one center more time.
**Decision:**
- `private.billing_terms` and `private.invoice_extensions` are append-only: the last row counts, the older ones are the history. Both are closed to every client; two admin RPCs (AAL2, audited) write them.
- An invoice stores its own due day and days of grace when it is issued, so a change never reaches back. An extension does not touch the invoice either (ADR-0037): the due day in force is read from the last extension.
- The list of centers gets its billing line from one function per row, for a page of 30.
**Consequences:** The list of centers takes 40 ms for a page (budget 100).

## ADR-0040 — Main pages behind a bottom bar, and small movements (2026-12-23)
**Context:** The owner found the first look lifeless: one long list of links, the same grey icons everywhere, nothing moving.
**Decision:**
- Every role gets a `NavigationBar` with two to five main pages. The first is a home page with the figures that matter; the rest of the places sit in groups that open and close. The pages of the bar follow the same permissions as the old links, and the server still refuses what a role may not do.
- Only the page in view exists. Its providers load again when it is opened, as with a pushed page, and `SecureScreen` ends with its page. The center dashboard is the exception: its answer is kept for one minute and tied to the signed-in user, because it is now the first thing an owner sees and costs 80 ms.
- Five accents (`AppAccent`) mark places, never states, and always come with a label. They pass 4.5:1 on white and on their own soft tone.
- Movements come from Flutter itself, no new package: 110 to 600 ms, never in the way of a tap, and off when the phone asks for less motion.
- The phone's own bars take the color of the page, in Dart and in the native theme.
**Consequences:** No new dependency and no new hot query. A new place needs a spot in a group, not a new line on the home page.

## ADR-0041 — Passwords change only with a permit (2026-12-23)
**Context:** Supabase Auth has its own endpoint for changing the password of the signed-in user. It skips the old password, our policy, the audit and the sign-out of other devices.
**Decision:** a trigger on `auth.users` refuses a change of password or email unless `svc_permit_password_change` was called for that user within the last 30 seconds. Only `service_role` can call it, and a permit works once. The Auth setting "require current password" is on as well.
**Why not the setting alone:** it lives in the dashboard of each project, can be forgotten, and still skips policy and audit.
**Consequences:** changing a password by hand in the Supabase dashboard fails too; use the admin app. New accounts are not affected.

## ADR-0042 — Deleting an account and taking a copy of a center (2026-12-23)
**Context:** Both stores require that an account can be deleted from inside the app. A center must be able to take its data with it (CLAUDE.md §7, Law 151/2020). Payments, attendance and the audit log are append-only and belong to the center.
**Decision:**
- The user asks in the app and can take it back. The platform admin carries it out: the login is closed for good, its password, sessions, phone number and notifications are removed. The records of the center stay.
- The owner of a center that is still open cannot be deleted; the center is suspended first.
- The owner takes a copy as one zip of six CSV files, in pages of 1,000 rows that follow an index, so the largest center costs the server no more per second than the smallest. Every copy is audited.
- The privacy policy and the terms are text files inside the app: they open without internet, and before signing in.
**Consequences:** The admin has to look at the list every week. The username of a deleted account is not given out again, because the hidden login address stays taken.
