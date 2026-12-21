# Assumptions

Business rules the owner has not decided yet. Each row: the rule, the default we chose, and where it is implemented.
Defaults come from CLAUDE.md section 14 unless marked otherwise. Change a default only after the owner decides, and record the decision here.

| # | Rule | Default chosen | Implemented in |
|---|---|---|---|
| A1 | Revenue recognition | Cash basis: recognized on the payment date. Package revenue split by the per-package percentages set by the center (must total 100%). | Phase: payments/accounting (not yet built) |
| A2 | Platform billing unit | Package: once per covered subject per overlapped month. Subject subscription: once per overlapped month. Per-session: counts for (student, subject, month) only if ≥ 1 attended session that month. Unique key on (center, student, subject, month). | Phase: platform billing (not yet built) |
| A3 | Subject bundle expiry | Expires on session exhaustion or end date, whichever comes first. Package expires at its end date. | Phase: subscriptions (not yet built) |
| A4 | "Subscription ending" alert | ≤ 2 sessions left or ≤ 5 days to expiry; configurable per center. | Phase: subscriptions (not yet built) |
| A5 | Teachers recording attendance | Allowed for own sessions only, if the center enables it (default ON). | Phase: attendance (not yet built) |
| A6 | Teacher note visibility | Private to teacher + center by default; teacher may flag "include in guardian report" or "visible to student". | Phase: exams/notes (not yet built) |
| A7 | Guardian WhatsApp | Only with recorded consent, approved Arabic templates, official WhatsApp Business Cloud API; opt-out honored immediately. | Phase: guardians (not yet built) |
| A8 | Student activation code | Required by default; center may disable with a warning. | Phase: auth (not yet built) |
| A9 | Weekly guardian report time | Friday 18:00 Africa/Cairo; configurable per center. | Phase: guardians (not yet built) |
| A10 | Receipt numbering | Per center per year, `<year>-<sequence>`, gapless (locked counter row). | Phase: payments (not yet built) |
| A11 | Attendance consumption priority | Active package covering the subject → active subject subscription with sessions left → per-session charge. Deterministic; server decides at sync. | Phase: attendance (not yet built) |
| A12 | Center timezone | `Africa/Cairo` by default (tz database, DST-aware), stored per center. | Phase: centers (not yet built) |
