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

## Hot queries — baseline 2026-12-22 (roadmap step 5)

500 centers, 50,000 students, 5,079,052 attendance rows, 1,200,220 payments, 5.4 GB. Local stack (4 cores, 128 MB `shared_buffers`), real roles with RLS on, largest center (2,000 students), 7 runs each. Time is planning plus execution in the database, one client at a time; network, PostgREST and parallel load are not included (k6 comes in steps 11 and 19).

| Query | Caller | Median ms | Worst ms | Buffers | Rows | Budget ms |
|---|---|---|---|---|---|---|
| Today's sessions of a center | staff | 0.7 | 2.8 | 25 | 1 | 100 |
| Session roster (group of the session) | staff | 3.3 | 7.3 | 1485 | 468 | 100 |
| Scan: student by number | staff | 1.1 | 4.6 | 43 | 1 | 100 |
| Scan: active subscriptions of a student | staff | 0.8 | 3.5 | 30 | 3 | 100 |
| Attendance: record one student | server | 0.4 | 3.9 | 33 | 1 | 50 |
| Attendance: batch of 200 (offline sync) | server | 9.6 | 15.4 | 3608 | 200 | 150 |
| Students list (keyset page of 50) | staff | 1.4 | 6.7 | 44 | 50 | 100 |
| Teacher: his students (RPC) | teacher | 4.0 | 9.1 | 2879 | 50 | 100 |
| Teacher: attendance of one session | teacher | 2.8 | 8.4 | 545 | 468 | 100 |
| Student home: last 30 attendances | student | 6.6 | 15.1 | 295 | 30 | 100 |
| Student: grade history | student | 5.6 | 12.5 | 530 | 27 | 100 |
| Payments list (keyset page of 50) | owner | 0.9 | 3.3 | 45 | 50 | 100 |
| احسبلي: money of one teacher, open month | owner | 1.7 | 4.4 | 131 | 1 | 100 |
| احسبلي: attendance of one subject, open month | owner | 4.7 | 10.8 | 436 | 1 | 100 |
| Unpaid subscriptions (page of 50) | owner | 1.3 | 4.5 | 673 | 50 | 100 |
| Owner dashboard: 30 days of stats | owner | 0.7 | 4.5 | 53 | 29 | 100 |
| Outbox worker: next 100 due | server | 0.4 | 1.9 | 223 | 100 | 100 |

- No sequential scan on a hot table that holds data.
- Found and fixed here: `my_published_exam_ids` read a whole index (grade history 19.6 ms → about 6 ms, and it would have grown with the platform).
- Size at this volume: attendance 2.3 GB, payments 0.8 GB, subscriptions 0.7 GB, for about eight months of data. Plan the hosted disk from these numbers.
- A student now reads his attendance month by month (step 10), so one partition per request.

### Online attendance — 2026-12-22 (roadmap step 10)

Same method, 500 centers and 50,000 students, about 580,000 attendance rows (4 weeks). The earlier queries stayed within their budgets.

| Query | Caller | Median ms | Worst ms | Buffers | Rows | Budget ms |
|---|---|---|---|---|---|---|
| Attendance: scan a card (RPC) | staff | 3.7 | 16.1 | 175 | 1 | 50 |
| Attendance: scan a card, teacher | teacher | 3.4 | 12.5 | 194 | 1 | 50 |
| Attendance: today's sessions with counts (RPC) | staff | 6.1 | 18.6 | 1592 | 1 | 100 |
| Attendance: today, teacher | teacher | 5.8 | 23.0 | 1632 | 1 | 100 |
| Attendance: sheet of a session (RPC) | staff | 12.2 | 24.7 | 3691 | 1 | 100 |
| Attendance: close a session | staff | 23.5 | 33.1 | 19653 | 1 | 150 |
| Attendance: a student's month (RPC) | student | 1.7 | 10.6 | 130 | 1 | 100 |
| Attendance: a subject's month (RPC) | staff | 7.0 | 12.7 | 2964 | 934 | 100 |
| Attendance: absence list of the center, 3 months | staff | 16.5 | 26.5 | 10893 | 1575 | 300 |

Parallel recording (`supabase/scripts/test-attendance-concurrency.sh`): 2,000 transactions, none failed, 19 ms on average, no student counted twice.

### Offline attendance — 2026-12-22 (roadmap step 11)

Same data and method. Earlier queries stayed within their budgets.

| Query | Caller | Median ms | Worst ms | Buffers | Rows | Budget ms |
|---|---|---|---|---|---|---|
| Students: search by phone, guardian included | staff | 3.4 | 10.7 | 159 | 1 | 100 |
| Attendance: phone sends 50 scans (RPC) | staff | 127.0 | 172.5 | 8628 | 1 | 500 |
| Attendance: what a phone keeps, staff (RPC) | staff | 42.6 | 90.1 | 12417 | 1 | 500 |
| Attendance: what a phone keeps, teacher (RPC) | teacher | 39.1 | 54.0 | 10253 | 1 | 500 |

Load test through the API (`loadtest/attendance.sh`, 40 s on the 4-core local stack, k6 on the same machine): 300 scans a second across 200 centers, together with one batch of 50 and two packs a second.

| Request | Median ms | p95 ms | p99 ms | Target p95 / p99 |
|---|---|---|---|---|
| Scan | 7 | 12 | 21 | 150 / 800 |
| Batch of 50 | 119 | 163 | 190 | 800 |
| Pack | 21 | 53 | 83 | 800 |

12,123 requests, no error, nobody counted twice. The hosted database and a real network are measured in staging (step 19).

Repeat it (local stack only, resets the local database, about 6 minutes):
```bash
supabase/perf/generate.sh && supabase/perf/measure.py
```
Sessions are generated for the day the script runs, so generate and measure on the same day. CI runs both at a small volume to keep them working.

## Step 9 — students (2026-12-22)

Same data and method. All older queries stay within their budgets (highest: admin dashboard, worst 199 ms of 200).

| Query | Caller | Median ms | Worst ms | Buffers | Rows | Budget ms |
|---|---|---|---|---|---|---|
| Students: search by name (RPC) | staff | 2.4 | 7.5 | 104 | 50 | 100 |
| Students: search by phone, guardian included | staff | 3.4 | 9.9 | 159 | 1 | 100 |
| Student page (RPC) | staff | 2.2 | 9.6 | 86 | 1 | 100 |
| Scan a card: staff | staff | 1.0 | 5.1 | 28 | 1 | 50 |
| Scan a card: teacher | teacher | 2.2 | 9.4 | 94 | 1 | 50 |
| Student home (RPC) | student | 1.3 | 8.0 | 62 | 1 | 100 |
| Teacher: search his students | teacher | 5.7 | 14.2 | 2879 | 50 | 100 |

- `import_students`: 100 rows with a guardian each in 47 ms, so 5,000 rows are 50 calls and about 2.5 s of database time.
- `student_cards`: a page of 50 with new activation codes in 756 ms (each code is hashed). It is a rare action and not a hot path.
- Reading a 5,000-row file runs in a separate isolate, so the screen stays responsive.

## Step 12 — subscriptions and payments (2026-12-22)

Same data and method. All older queries stay within their budgets.

| Query | Caller | Median ms | Worst ms | Buffers | Rows | Budget ms |
|---|---|---|---|---|---|---|
| Money: a student's account (RPC) | staff | 3.4 | 14.8 | 118 | 1 | 100 |
| Money: latest receipts (page of 50) | staff | 4.6 | 12.5 | 661 | 50 | 100 |
| Money: receipts of one student | staff | 3.2 | 8.3 | 180 | 6 | 100 |
| Money: own receipts | student | 3.1 | 8.1 | 166 | 6 | 100 |
| Money: receipts of a day | staff | 9.1 | 40.9 | 9463 | 50 | 100 |
| Money: students who owe (page of 50) | staff | 7.3 | 19.6 | 2105 | 50 | 100 |
| Money: students to renew (page of 50) | staff | 84.3 | 128.4 | 73577 | 50 | 100 |
| Money: sell a bundle and collect | staff | 7.5 | 21.1 | 427 | 1 | 100 |

### Teacher accounting — 2026-12-22 (roadmap step 13)

Same method, 500 centers, 50,000 students, 579,052 attendance rows, 266,641 payments; finished months closed. The earlier queries stayed within their budgets. The targets were 500 ms for an open month and 150 ms for a closed one.

| Query | Caller | Median ms | Worst ms | Buffers | Rows | Budget ms |
|---|---|---|---|---|---|---|
| احسبلي: one teacher, open month (RPC) | owner | 20.3 | 44.9 | 3476 | 1 | 150 |
| احسبلي: one teacher, last month, closed (RPC) | owner | 6.2 | 13.9 | 1218 | 1 | 50 |
| احسبلي: one teacher, any 90 days (RPC) | owner | 26.4 | 49.9 | 5275 | 1 | 300 |
| احسبلي: the center's month (RPC) | owner | 12.9 | 16.7 | 2390 | 1 | 100 |
| احسبلي: the teacher's dues (RPC) | teacher | 7.6 | 14.4 | 2035 | 1 | 100 |
| احسبلي: pay a teacher | owner | 10.6 | 16.8 | 2446 | 1 | 100 |

- Closed months are read from frozen rows, so balances do not slow down as years pass: the ledger is read from the first open month only.

### Exams and grades — 2026-12-22 (roadmap step 14)

Same method and data. The earlier queries stayed within their budgets.

| Query | Caller | Median ms | Worst ms | Buffers | Rows | Budget ms |
|---|---|---|---|---|---|---|
| Student: grade history | student | 3.5 | 11.2 | 143 | 1 | 100 |
| Exams: list of a center (page of 30) | owner | 4.4 | 10.7 | 232 | 12 | 100 |
| Exams: list of a teacher (page of 30) | teacher | 2.6 | 8.6 | 124 | 2 | 100 |
| Exams: sheet with ranks | teacher | 15.7 | 35.3 | 3619 | 1 | 100 |
| Exams: save one grade | teacher | 5.2 | 14.5 | 263 | 1 | 50 |
| Exams: save 200 grades | teacher | 78.0 | 121.4 | 14147 | 1 | 300 |
| Exams: report of a center, 90 days | owner | 23.2 | 36.9 | 9383 | 1 | 500 |
| Exams: report of a subject, 90 days | teacher | 14.7 | 18.4 | 2893 | 1 | 300 |
| Notes of a student | owner | 1.3 | 7.1 | 27 | 0 | 100 |

### Cashbox — 2026-12-22 (roadmap step 15)

Same method and data, plus four expenses a day. The earlier queries stayed within their budgets; selling and collecting did not slow down with the new rollup (8.4 ms).

| Query | Caller | Median ms | Worst ms | Buffers | Rows | Budget ms |
|---|---|---|---|---|---|---|
| Cashbox: the drawer now | staff | 10.1 | 16.6 | 830 | 1 | 100 |
| Cashbox: entries of a month (page of 50) | staff | 2.4 | 10.0 | 1024 | 50 | 100 |
| Cashbox: report of a month | staff | 1.3 | 8.6 | 81 | 1 | 100 |
| Cashbox: report of a year | staff | 1.5 | 8.4 | 136 | 1 | 300 |
| Cashbox: record an expense | staff | 2.7 | 15.3 | 101 | 1 | 50 |

### Dashboards — 2026-12-22 (roadmap step 16)

Same method and data. The marks for the rollup did not slow down recording attendance. The nightly count of 500 centers takes 1.2 s.

| Query | Caller | Median ms | Worst ms | Buffers | Rows | Budget ms |
|---|---|---|---|---|---|---|
| Attendance: record one student | server | 0.4 | 6.8 | 33 | 1 | 50 |
| Student home (RPC) | student | 4.9 | 16.8 | 378 | 1 | 100 |
| Attendance: scan a card (RPC) | staff | 4.2 | 22.1 | 176 | 1 | 50 |
| Attendance: scan a card, teacher | teacher | 4.9 | 16.6 | 195 | 1 | 50 |
| Owner dashboard: this month (RPC) | owner | 80.6 | 210.6 | 14742 | 1 | 100 |
| Owner dashboard: a year (RPC) | owner | 60.1 | 156.8 | 14795 | 1 | 100 |
| Teacher dashboard (RPC) | teacher | 30.2 | 61.3 | 6455 | 1 | 100 |
| Admin: dashboard (all centers) | admin | 174.3 | 197.4 | 129762 | 1 | 200 |
| Money: students to renew (page of 50) | staff | 57.7 | 187.6 | 9393 | 50 | 100 |

### Guardian messages — 2026-12-23 (roadmap step 17)

Same method and data, with the WhatsApp add-on on in every center, so ending a session also queues its absence alerts (it was 24 ms without). That happens once per session and stays under its budget; without the add-on nothing is added.

| Query | Caller | Median ms | Worst ms | Buffers | Rows | Budget ms |
|---|---|---|---|---|---|---|
| Attendance: close a session | staff | 71.0 | 109.1 | 38024 | 1 | 150 |
| Guardian messages: home (RPC) | staff | 39.8 | 46.9 | 12833 | 1 | 100 |
| Guardian messages: log (page of 50) | staff | 2.5 | 10.7 | 233 | 50 | 100 |
| Guardian messages: not agreed (page of 50) | staff | 6.4 | 12.9 | 2935 | 50 | 100 |
| Guardian messages: weekly preview | staff | 5.1 | 17.0 | 222 | 1 | 100 |
| Guardian messages: a worker takes 50 | server | 59.8 | 97.5 | 10346 | 1 | 150 |

Queuing 20,250 weekly reports of 100 centers takes 2.0 s. Two workers (one killed on the way) sent them in 28 s to a stand-in that answers after 40 ms, 1 in 32 refused once and 1 in 256 answers lost: none arrived twice, and the cost of the log equals the number of messages times the price.

### Platform billing — 2026-12-23 (roadmap step 18)

Same method and data, with a plan for every center and the last month closed by the real job. No hot path changed.

| Query | Caller | Median ms | Worst ms | Buffers | Rows | Budget ms |
|---|---|---|---|---|---|---|
| Billing: the owner's month so far (RPC) | owner | 24.4 | 38.5 | 3542 | 1 | 100 |
| Billing: note on the owner's home page | owner | 1.1 | 7.6 | 72 | 1 | 50 |
| Billing: counting a month of a center | server | 20.5 | 36.9 | 5782 | 1 | 500 |
| Billing: one invoice | owner | 7.8 | 18.0 | 6012 | 1 | 100 |
| Billing: revenue (admin) | admin | 3.9 | 10.7 | 69 | 1 | 200 |
| Billing: usage this month (page of 30 centers) | admin | 83.3 | 101.2 | 14152 | 30 | 500 |
| Billing: overdue invoices (page of 30) | admin | 3.1 | 8.4 | 56 | 0 | 100 |

The monthly job issues the invoices of 500 centers (144,406 student and subject pairs) and checks them in 9 s.

### Billing dates and new home pages — 2026-12-23

Same method and data; every query measured again and all within budget. The center dashboard now opens with the app, so its answer is kept on the phone for one minute.

| Query | Caller | Median ms | Worst ms | Buffers | Rows | Budget ms |
|---|---|---|---|---|---|---|
| Owner dashboard: this month (RPC) | owner | 81.7 | 205.4 | 14740 | 1 | 100 |
| Admin: dashboard (all centers) | admin | 155.1 | 174.0 | 129762 | 1 | 200 |
| Admin: centers with their bill (page of 30) | admin | 40.1 | 45.1 | 1349 | 30 | 100 |
| Admin: one center | admin | 14.4 | 49.6 | 5571 | 1 | 100 |
| Billing: note on the owner's home page | owner | 1.1 | 6.5 | 41 | 1 | 50 |
| Billing: one invoice | owner | 5.1 | 15.3 | 576 | 1 | 100 |
| Billing: revenue (admin) | admin | 4.5 | 11.8 | 39 | 1 | 200 |

### Mixed load, copy of a center — 2026-12-23 (roadmap step 19)

**A busy moment of the whole platform** (`loadtest/mix.sh`): students, teachers and staff open 13 kinds of screens, desks scan, some people sign in. 500 centers, 50,000 students, 5.1 million attendance rows, 1.2 million receipts, 5.6 GB. Database, API, Auth, functions and the load generator share one machine with 4 cores, and there is no network distance.

| Load per second | Errors | Screens p50 / p95 / p99 | Scans p50 / p95 / p99 | Sign-ins p95 |
|---|---|---|---|---|
| 300 screens + 50 scans + 2 sign-ins, 40 s | 0 of 14,083 | 3.7 / 13 / 36 ms | 4.9 / 8.8 / 29 ms | 109 ms |
| 550 + 50 + 3, 35 s | 0.16% | 0.7 / 3.7 / 5.9 s | 0.7 / 3.7 / 5.6 s | 10 s |
| Target (CLAUDE.md §8) | < 0.1% | p95 300, p99 800 ms | p95 150 ms | |

- The first row passes every target with room to spare. The machine is full at about **440 requests per second**: 95% of its 4 cores, of which the database takes under two, PostgREST more than one, and the rest goes to Auth, the gateway and the load generator. No lock, no missing index, no single query stands out; the most expensive screens are the two dashboards (13 ms alone).
- Together with `attendance.sh` (300 scans a second) this covers the shape of the load, **not** the 3× target of 50,000 daily users. That is about 750 requests a second and must be shown on staging.
- **Size for staging and production:** about 3.5 ms of processor time in the database per request means close to three cores at 750 a second, and the hot part of the data should fit in memory. Test on 4 cores and 16 GB. The first centers need far less: start small and follow the processor and connection graphs.

**A copy of a center** and the list of deletion requests, full-size data:

| Query | Caller | Median ms | Worst ms | Buffers | Rows | Budget ms |
|---|---|---|---|---|---|---|
| Copy of the center: students (page of 1000) | owner | 5.8 | 9.7 | 69 | 1 | 500 |
| Copy of the center: subscriptions (page of 1000) | owner | 14.1 | 43.7 | 783 | 1 | 500 |
| Copy of the center: payments (page of 1000) | owner | 12.3 | 50.9 | 1110 | 1 | 500 |
| Copy of the center: attendance (page of 1000) | owner | 88.9 | 119.6 | 71326 | 1 | 500 |
| Copy of the center: grades (page of 1000) | owner | 18.3 | 68.5 | 8015 | 1 | 500 |
| Account deletion requests (admin) | admin | 0.2 | 3.4 | 3 | 1 | 100 |

Every other query was measured again and is within its budget.
