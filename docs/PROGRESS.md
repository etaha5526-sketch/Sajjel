# Progress

A new session must be able to continue from this file plus DECISIONS, ASSUMPTIONS and THREAT_MODEL.

## Status

| Phase | Name | Status |
|---|---|---|
| 0 | Foundations (repo, tooling, skeletons, guards, CI) | ✅ Done (2026-12-21) |
| 1 | Identity & tenancy core | ⏭ Next |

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
| P0-2 | Release signing for Android (upload key in CI secrets, `key.properties` locally). Release builds use debug keys until then. | Dev, release phase |
| P0-3 | ~~Android build not verified~~ Done 2026-12-21: CI builds obfuscated release APKs for both flavors (green). | — |
| P0-4 | ~~Pin GitHub Actions and scanner Docker images to commit SHAs / digests.~~ Done 2026-12-21. Add a dependency-update routine (Dependabot/Renovate) for these pins. | Dev, Phase 1 |
| P0-5 | Create Supabase cloud projects `dev`, `staging`, `prod`; enable PITR on prod; perform and record a restore drill. | Owner + Dev |
| P0-6 | GitHub: set default branch to `main`, delete temporary branch `claude/access-check`, protect `main` (require CI + PR). | Owner |
| P0-7 | Legal review for Egypt PDPL (Law 151/2020) before launch. | Owner |

## Next: Phase 1 — Identity & tenancy core (proposed)
- Tables: `centers`, `profiles`, `center_memberships` (owner/staff/teacher), `staff_permissions`, `teachers` (Teacher ID), `students` (center-scoped ID), `audit_log` (partitioned by month) + `pg_cron` partition job, `feature_flags`.
- Custom Access Token Hook (role + center claims); `private` membership helpers; RLS + pgTAP per role × table × operation, cross-tenant tests.
- Edge Functions: admin bootstrap script, login wrapper (rate limits, identical errors), center creation by Admin, teacher signup (CAPTCHA), student activation with one-time code, password change/reset.
- App: `supabase_flutter`, secure token storage, login screens per role, forced password change.
