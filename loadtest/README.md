# Load tests (k6)

Scenarios that simulate the realistic mix in CLAUDE.md §8 (logins, today's roster, attendance bursts, student home, dashboards, reports). Run in **staging** only, with synthetic data, against the 3× target before each release. Record results in `docs/PERF_BASELINE.md`.

`smoke.js` checks that the stack answers. `attendance.sh` runs 300 scans a second, batches from offline phones and offline packs against the local stack; first generate data with `supabase/perf/generate.sh 500 50000 4`.

```bash
k6 run -e BASE_URL=http://127.0.0.1:54321 -e PUBLISHABLE_KEY=<publishable key> loadtest/smoke.js
```

```bash
loadtest/attendance.sh 300 40
```

`mix.sh` is the realistic mix: 13 kinds of screens, scans and sign-ins at once, with the targets of CLAUDE.md §8 as limits. Use the full data (`supabase/perf/generate.sh`, 5 minutes) for a result worth recording.

```bash
loadtest/mix.sh 300 50 2 40
```
