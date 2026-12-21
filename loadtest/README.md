# Load tests (k6)

Scenarios that simulate the realistic mix in CLAUDE.md §8 (logins, today's roster, attendance bursts, student home, dashboards, reports). Run in **staging** only, with synthetic data, against the 3× target before each release. Record results in `docs/PERF_BASELINE.md`.

Phase 0 contains only a smoke script that checks the stack answers. Real scenarios are added with each feature phase.

```bash
k6 run -e BASE_URL=http://127.0.0.1:54321 -e PUBLISHABLE_KEY=<publishable key> loadtest/smoke.js
```
