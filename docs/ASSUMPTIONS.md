# Assumptions

Business rules the owner has not decided yet. Each row: the rule, the default we chose, and where it is implemented.
Defaults come from CLAUDE.md section 14 unless marked otherwise. Change a default only after the owner decides, and record the decision here.

| # | Rule | Default chosen | Implemented in |
|---|---|---|---|
| A1 | Revenue recognition | Cash basis: recognized on the payment date. Package revenue split by the per-package percentages set by the center (must total 100%). | Phase: payments/accounting (not yet built) |
| A2 | Platform billing unit | Package: once per covered subject per overlapped month. Subject subscription: once per overlapped month. Per-session: counts for (student, subject, month) only if ≥ 1 attended session that month. Unique key on (center, student, subject, month). | Phase: platform billing (not yet built) |
| A3 | Subject bundle expiry | Expires on session exhaustion or end date, whichever comes first. Package expires at its end date. | Phase: subscriptions (not yet built) |
| A4 | "Subscription ending" alert | ≤ 2 sessions left or ≤ 5 days to expiry; configurable per center. | Phase: subscriptions (not yet built) |
| A5 | Teachers recording attendance | Allowed for own sessions only, if the center enables it (default ON). | Setting `centers.teachers_can_record_attendance`; enforcement in the attendance phase |
| A6 | Teacher note visibility | Private to teacher + center by default; teacher may flag "include in guardian report" or "visible to student". | Phase: exams/notes (not yet built) |
| A7 | Guardian WhatsApp | Only with recorded consent, approved Arabic templates, official WhatsApp Business Cloud API; opt-out honored immediately. | Phase: guardians (not yet built) |
| A8 | Student activation code | Required by default; center may disable with a warning. | `centers.require_activation_code`, `svc_check_activation` |
| A9 | Weekly guardian report time | Friday 18:00 Africa/Cairo; configurable per center. | Phase: guardians (not yet built) |
| A10 | Receipt numbering | Per center per year, `<year>-<sequence>`, gapless (locked counter row). | Phase: payments (not yet built) |
| A11 | Attendance consumption priority | Active package covering the subject → active subject subscription with sessions left → per-session charge. Deterministic; server decides at sync. | Phase: attendance (not yet built) |
| A12 | Center timezone | `Africa/Cairo` by default (tz database, DST-aware), stored per center. | `centers.timezone` |
| A13 | Activation code format and life | 8 Crockford base32 characters shown as `XXXX-XXXX`, stored as bcrypt, valid 30 days, single use; a new code replaces the old one. | `private.issue_activation_code` |
| A14 | Rate limits and lockout | Login: 30 requests / 10 min per IP; 5 failures / 15 min per account lock it for 5 min, doubling per lock up to 24 h. Activation: 10 / hour per IP, 5 failures / hour per student. Teacher signup: 5 / hour per IP. Teacher ID lookup: 20 / hour per user. Password change: 5 wrong old passwords / 15 min. | `supabase/functions/*`, `private.rate_limit_hit` |
| A15 | Center code | Auto-generated 6-digit code unless the admin types one (`[a-z0-9]{4,12}`). Student logins use it. | `svc_create_center` |
| A16 | Generated passwords | 12 characters from an unambiguous alphabet, shown once (admin → owner, owner → staff, resets). The account must change it at first login. | `_shared/crypto.ts`, `must_change_password` |
| A17 | Revenue share type | Percentage only (basis points), one general share per teacher and center plus optional per-subject overrides. Changes start today or later, never in the past. Set by the owner only. | `set_teacher_agreement`, `private.applicable_agreement` |
| A18 | Teacher without an agreed share | An invitation may carry no share. Until the owner sets one there is no agreement; the payments step must handle this case explicitly (warn, never guess a share). | `respond_teacher_invitation` |
| A19 | Invitation life | 14 days, one pending invitation per teacher and center; can be sent again after a rejection, cancellation or expiry. A teacher who returns keeps his last agreed share unless new terms are proposed. | `teacher_invitations`, cron `teacher-invitations-expiry` |
| A20 | Reading the catalog | Owner and every staff member of the center read subjects, prices and packages (needed to enroll and collect); only `catalog.manage` changes them. Teachers read their own subjects, students their enrolled ones; neither sees package splits. | Policies in `20261222110000` |
| A21 | Archiving a subject | Refused while an active package contains it; otherwise closes its prices and ends its enrollments. Removing a teacher is refused while he has active subjects. | `archive_subject`, `remove_teacher` |
| A22 | Guardian data | Read with `students.read` or `guardians.manage`, written with `students.write` or `guardians.manage`; never visible to teachers, students or the admin. Consent is per channel and per phone number: a new number needs a new consent. | `save_guardian_contact`, `private.has_guardian_consent` |
