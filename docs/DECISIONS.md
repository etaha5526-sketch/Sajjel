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
