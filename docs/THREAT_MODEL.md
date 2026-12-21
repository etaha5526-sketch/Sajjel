# Threat Model (STRIDE)

Updated every phase. Status: **Phase 0 — foundations only**; no business data or endpoints exist yet.

## Assets
- Student personal data (includes minors), guardian contacts.
- Money records: payments, receipts, allocations, cashbox, platform invoices.
- Credentials and sessions of all roles; the Admin account (highest privilege).
- Tenant isolation itself (one center must never see another).

## Trust boundaries
1. Mobile app (untrusted client) ↔ Supabase API (PostgREST/RPC/Edge Functions).
2. Edge Functions (hold the secret key) ↔ Postgres.
3. Public flavor ↔ Admin flavor (admin code must not exist in the public binary).
4. Platform ↔ third parties (WhatsApp Cloud API, Sentry) — later phases.

## STRIDE

| Threat | Example | Control (planned / done) |
|---|---|---|
| **S**poofing | Guessing a numeric Student ID to activate someone else's account | One-time activation code (A8); identical error messages; rate-limited login wrapper; CAPTCHA on teacher signup. *Planned: auth phase.* |
| **S**poofing | Stolen Admin password | TOTP MFA (AAL2) required for every admin RPC/function; admin flavor distributed privately; root/jailbreak block. *Planned.* |
| **T**ampering | Client edits a payment or attendance row | Append-only tables (no UPDATE/DELETE grants); privileged writes only via `SECURITY DEFINER` RPCs that re-check authorization. *Baseline done: default privileges revoked (ADR-0006).* |
| **T**ampering | Modified app bypassing UI permission checks | All permissions enforced in RLS/RPCs; UI hiding is cosmetic. *Guard tests done.* |
| **R**epudiation | Staff denies voiding a receipt | Append-only `audit_log` with actor, role, request id; reversing entries need reason. *Planned.* |
| **I**nformation disclosure | Center A reads center B via API | RLS forced on every table, default deny; cross-tenant pgTAP tests per table. *Guard test done; per-table tests with each table.* |
| **I**nformation disclosure | Teacher sees guardian phone or finance | Column-limited views/RPCs for teachers; policy tests. *Planned.* |
| **I**nformation disclosure | PII in logs / crash reports / screenshots | Sentry PII scrubbing; `FLAG_SECURE` on sensitive screens; no PII logging. *Planned.* |
| **I**nformation disclosure | Secret key shipped in the app | Only the publishable key in the app; secrets only in Edge Function secrets/Vault; gitleaks in CI. *Done: env templates, gitignore, CI secret scan.* |
| **D**enial of service | Login brute force / Teacher ID enumeration | Per-account and per-IP rate limits with backoff and lockout. *Planned.* |
| **D**enial of service | Attendance burst overloads DB | Batched idempotent sync RPC, partitioned tables, pooler, load tests. *Planned.* |
| **E**levation of privilege | `SECURITY DEFINER` function hijacked via `search_path` | `set search_path = ''`, qualified names, `revoke execute from public`. *Rule recorded; enforced in review checklist.* |
| **E**levation of privilege | Admin screens reachable from public app | Separate entrypoint; architecture test blocks admin imports in public code (ADR-0004). *Done.* |

## Open risks
- Legal review for Egypt PDPL (Law 151/2020) before launch — owner action.
- iOS flavor hardening not yet configured (needs macOS build host).
