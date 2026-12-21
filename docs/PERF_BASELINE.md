# Performance Baseline

Release gates from CLAUDE.md §8. Every hot-path change is compared against the numbers recorded here.

## Targets
| Metric | Target |
|---|---|
| API reads p95 / p99 | < 300 ms / < 800 ms |
| Attendance record (server) p95 | < 150 ms; UI confirms instantly (optimistic) |
| App cold start (mid-range Android) | < 2.5 s |
| Error rate | < 0.1% |
| Load | 50k DAU, 10–15k concurrent peak, × 3 headroom |
| Release AAB size budget | ≤ 25 MB per ABI split (to be confirmed at first release build) |

## Test data volume for EXPLAIN checks
500 centers, 50k students, 5M attendance rows (synthetic only).

## Measurements
| Date | Phase | Scenario | Result | Notes |
|---|---|---|---|---|
| 2026-12-21 | 0 | — | No hot paths exist yet | Baseline starts with the first data phase |
| 2026-12-21 | 0 | Release APK size (universal, all ABIs, R8 + obfuscation) | 45.0 MB public / 45.0 MB admin | Store builds use AAB with per-ABI splits; measure the per-ABI download size at the first AAB build |
| 2026-12-21 | 1 | Release APK size (universal, all ABIs, R8 + obfuscation) | 50.3 MB public / 50.2 MB admin | +5.3 MB from `supabase_flutter` (and its native plugins), `flutter_secure_storage`, `qr_flutter`. Expected one-time cost of the backend client; per-ABI AAB downloads will be about a third of this |
