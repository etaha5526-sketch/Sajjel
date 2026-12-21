# PR self-review checklist

- [ ] Plan written; scope matches the phase.
- [ ] `dart format`, `flutter analyze` (zero warnings), `flutter test` green.
- [ ] `supabase db reset` applies all migrations from empty; `supabase test db` green.
- [ ] Every new table: `center_id` (if tenant-owned), RLS enabled + forced, explicit grants, policies per role, pgTAP allowed/forbidden + cross-tenant tests.
- [ ] Every `SECURITY DEFINER` function: `set search_path = ''`, qualified names, `revoke execute ... from public`, explicit grants, input validation.
- [ ] Money as integer minor units; no `double`.
- [ ] Append-only tables have no UPDATE/DELETE grants.
- [ ] Queries indexed; EXPLAIN checked for hot paths; PERF_BASELINE updated if relevant.
- [ ] No secrets, PII or real data in code, tests, logs, seeds or screenshots.
- [ ] User-facing strings in ARB files (Arabic first); app name read from `AppBranding`.
- [ ] Docs updated: PROGRESS, DECISIONS, ASSUMPTIONS, THREAT_MODEL.
