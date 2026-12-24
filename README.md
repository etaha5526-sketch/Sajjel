# centers_app (temporary code name)

Multi-tenant app for running educational centers (سناتر). Flutter (Android + iOS) + Supabase.

- Rules for contributors and AI sessions: [`CLAUDE.md`](CLAUDE.md)
- Status and next steps: [`docs/PROGRESS.md`](docs/PROGRESS.md)
- Local setup: [`docs/RUNBOOK.md`](docs/RUNBOOK.md)
- Release and stores: [`docs/RELEASE.md`](docs/RELEASE.md), limitations: [`docs/KNOWN_LIMITATIONS.md`](docs/KNOWN_LIMITATIONS.md)
- Launch plan and gates: [`docs/LAUNCH.md`](docs/LAUNCH.md)
- First steps for the admin: [`docs/ADMIN_GUIDE.md`](docs/ADMIN_GUIDE.md)

| Folder | Contents |
|---|---|
| `app/` | Flutter app (flavors `public` and `admin`) |
| `supabase/` | Migrations, Edge Functions, pgTAP tests, local config |
| `docs/` | Progress, decisions, assumptions, threat model, performance, runbook |
| `site/` | Public pages for the stores: privacy, terms, account deletion |
| `loadtest/` | k6 load test scenarios |
