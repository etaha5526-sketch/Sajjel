# Threat Model (STRIDE)

Updated every phase. Status: everything up to roadmap step 18 is built. Reviewed as a whole on 2026-12-23: `SECURITY_REVIEW.md`.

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
| **S**poofing | Guessing a numeric Student ID to activate someone else's account | One-time bcrypt activation code (A8, A13); identical errors for wrong center/number/code; per-IP and per-student limits (A14); CAPTCHA required outside local. *Done (app widget: done).* |
| **S**poofing | Stolen Admin password | TOTP MFA: every admin RPC/function and admin RLS policy requires `aal2`; the admin app routes to MFA first; admin flavor distributed privately. *Done (admin app refuses rooted Android devices, blocks screenshots and locks after 5 idle minutes; iOS checks open: P0-1).* |
| **T**ampering | Client edits a payment or attendance row | Append-only tables (no UPDATE/DELETE grants); privileged writes only via `SECURITY DEFINER` RPCs that re-check authorization. *Baseline done: default privileges revoked (ADR-0006).* |
| **T**ampering | Modified app bypassing UI permission checks | All permissions enforced in RLS/RPCs; UI hiding is cosmetic. *Guard tests done.* |
| **R**epudiation | Staff denies voiding a receipt | Append-only partitioned `audit_log` (actor, role, request id, field names only): logins, lockouts, password changes/resets, permission and center changes. *Done for identity.* |
| **I**nformation disclosure | Center A reads center B via API | RLS forced on every table, default deny; cross-tenant pgTAP tests per table. *Guard test done; per-table tests with each table.* |
| **I**nformation disclosure | Teacher sees guardian phone or finance | No table access to `students`, guardians or package splits; `my_teaching_students` returns number, name and grade of students enrolled in his own active subjects. pgTAP tests. *Done.* |
| **I**nformation disclosure | PII in logs / crash reports / screenshots | Sentry scrubbing, logger without free text, `FLAG_SECURE` on password screens and the whole admin app (ADR-0025). *Done on Android; finance and student screens add it as they are built.* |
| **I**nformation disclosure | Secret key shipped in the app | Only the publishable key in the app; secrets only in Edge Function secrets/Vault; gitleaks in CI. *Done: env templates, gitignore, CI secret scan.* |
| **D**enial of service | Login brute force / Teacher ID enumeration | Per-account and per-IP limits with exponential lockout (A14); Teacher ID lookup limited and returns the name only; Auth sees the real client IP (`Sb-Forwarded-For`). *Done.* |
| **D**enial of service | Attendance burst overloads DB | One short call per scan, batches of at most 200, partitioned tables; 300 scans a second in `loadtest/attendance.sh`. *Done locally; staging: step 19.* |
| **E**levation of privilege | `SECURITY DEFINER` function hijacked via `search_path` | `set search_path = ''`, qualified names, `revoke execute from public`. *Rule recorded; enforced in review checklist.* |
| **S**poofing | Calling the Auth password endpoint directly to skip the wrapper | Synthetic emails are peppered HMACs (ADR-0014); public signup disabled (ADR-0009). *Done.* |
| **I**nformation disclosure | A copy of all center data is taken by staff or with a borrowed phone | Owner only; every copy is audited; the app locks when idle (ADR-0042). *Done.* |
| **E**levation of privilege | A borrowed or stolen session sets a new password through the Auth API and takes the account over | Trigger on `auth.users`: only with a one-time permit from our functions (ADR-0041). *Done, pgTAP and end to end.* |
| **D**enial of service | Limits per address lock out honest people behind a mobile network | Only failures count per address, short locks; a busy Auth server never signs anybody out (SR-2, SR-3). *Done.* |
| **S**poofing | Stolen session token reused after password change or disabling | Password change revokes other sessions; reset and disabling revoke all; disabling also bans in Auth; 15-min access tokens. *Done.* |
| **I**nformation disclosure | Tokens read from device storage | Sessions only in Keystore/Keychain (ADR-0016); `allowBackup=false`. *Done.* |
| **E**levation of privilege | Staff resets the owner's password or another center's account | `svc_can_reset_password` matrix (owner → own staff only, admin AAL2 → any non-admin; a student's password: admin only, A36); pgTAP + contract tests. *Done.* |
| **T**ampering | Changing old prices, shares or consents to alter dues | Versioned/append-only rows with triggers that also bind the table owner (ADR-0020); no back-dated agreements. *Done.* |
| **I**nformation disclosure | Staff learns a teacher's revenue share | Agreements and proposed terms readable by owner, that teacher and admin (agreements only) (ADR-0021). *Done.* |
| **T**ampering | A bug links a row to another center's data | Composite `(center_id, id)` foreign keys. *Done for new tables.* |
| **T**ampering | Staff hides cash or edits a receipt | Gapless receipt numbers, append-only payments and cashbox, void/refund needs its own permission and a reason, three ledgers checked at commit. *Done (day close: step 15).* |
| **T**ampering | Double tap, retry or two staff collect twice | Row lock per subscription, unique `request_id`, over-payment refused; parallel test in CI. *Done.* |
| **T**ampering | Leaked secret key used to erase history | `service_role` has no UPDATE/DELETE/TRUNCATE on append-only tables (ADR-0023). *Done.* |
| **T**ampering | Attendance replayed, duplicated or silently changed | One row per student and session, client event id, no delete, reason and history for each correction. The phone's batch follows the same rules. *Done, with parallel tests in CI.* |
| **I**nformation disclosure | Teacher learns what a student owes from the scan result | The server leaves amounts out of the answer unless the caller has `payments.collect`; pgTAP checks it. *Done.* |
| **R**epudiation | Somebody marks a friend present, or removes an absence later | Every record names its author; after 10 minutes or the end of the session a change needs `attendance.edit` and a reason, and is audited. *Done.* |
| **T**ampering | A student's name runs as a formula in an exported file | CSV cells starting with `=`, `+`, `-` or `@` are quoted. *Done.* | |
| **I**nformation disclosure | Student reads unpublished or other students' grades, or a private note | Policies on publication and own student; pgTAP matrix of every role and staff permission. *Done.* |
| **T**ampering | Closed month or issued invoice changed later | Frozen by triggers, no rewrite grants. *Done.* |
| **E**levation of privilege | Admin screens reachable from public app | Separate entrypoint; architecture test blocks admin imports in public code (ADR-0004). *Done.* |
| **I**nformation disclosure | Admin account opens students' and guardians' data of all centers (A39) | AAL2, read-only RPCs, tables closed, an audit row the center owner sees, private app with screenshot blocking and idle lock. *Done. Accepted by the owner; contracts must tell the centers.* |
| **E**levation of privilege | Someone else calls `admin-bootstrap` first | No input: login comes from dashboard secrets; without them 404; refused once an admin exists; stubbed after use. *Done.* |
| **E**levation of privilege | A staff member raises his own permissions, or an owner unlocks an account the platform locked | `set_staff_permissions` and `set_staff_disabled` accept only the owner of that center and only his staff; `disabled_by` protects platform locks; pgTAP role matrix. *Done.* |
| **S**poofing | A student shows a copy or photo of another student's card | The scan shows name and grade to the person at the door; a lost card is replaced and the old QR stops. A photo cannot be told from a card: accepted. |
| **I**nformation disclosure | Someone scans a found card or tries tokens | 80-bit random token; `student_by_card` needs a signed-in user of that center and returns name, number and grade only; teachers get their own students only. *Done, pgTAP.* |
| **I**nformation disclosure | A teacher reads phones, guardians or staff notes | `my_teaching_students` returns number, name and grade; other columns are not granted; pgTAP. *Done.* |
| **D**enial of service | A prepared spreadsheet unpacks to a huge size | 5 MB file limit, unpacked size, line and column limits, separate isolate. *Done.* |
| **I**nformation disclosure | Printed or shared card PDFs with activation codes | Codes are single use and expire; printing is audited; the code screen blocks screenshots. The file itself is in the user's hands: accepted. |
| **I**nformation disclosure | A lost or stolen phone holds names and grades of two days' students | SQLCipher-format file, key in Keystore/Keychain, deleted on sign-out, cards only as hashes, no phones or guardians; money only for who may collect. *Done.* |
| **R**epudiation | Staff takes cash offline and makes it disappear | A cash record cannot be undone on the phone; what the server refuses is audited there with the amount. *Done.* A phone that never connects again hides it: accepted by the owner (A62); the student's debt stays visible. |
| **T**ampering | A changed phone clock, or a made-up time, to record into an ended session | Only within 7 days, never outside the session's own day by more than a day, audited as a correction with the author. *Done.* |
| **S**poofing | Another user of the same phone sends or sees somebody's records | Every row belongs to one user id; the batch runs with the sender's own session and permissions. *Done.* |
| **T**ampering | A lost answer or a double tap pays twice | One request id per action, derived ids per debt, row locks. Tested in CI with parallel desks and scans. *Done.* |
| **R**epudiation | Staff sells a subscription and cancels it to erase a student's debts | Cancelling needs `payments.void` and a reason; sale, covered debt and cancellation are audited with amounts. *Done.* The owner should give this permission to few people. |
| **I**nformation disclosure | A student or another center reads receipts by id | The center and the student come from the session; other ids return nothing; staff names and reasons are left out for students. *Done (pgTAP).* |
| **I**nformation disclosure | A shared receipt PDF reaches the wrong person | It holds name, number, subject and amounts, no phones and no guardians. The user chooses the recipient: accepted. |

### Teacher accounting (roadmap step 13)
| Category | Threat | Mitigation and status |
|---|---|---|
| **S**poofing / **E**levation | A teacher asks for another teacher's or center's figures | The server compares the caller with the teacher asked for; the center's figures are removed on the server, not in the app. *Done (pgTAP).* |
| **T**ampering | Two people pay the same dues at once, or a retry pays twice | Row lock on the teacher and one request id per dialog. Parallel test in CI. *Done.* |
| **T**ampering | Figures of a finished month are changed later | Closed months refuse writes for everybody, and a nightly check compares them with the ledger. *Done.* |
| **R**epudiation | Staff records a payout that the teacher never received | It is recorded under the staff member's name and audited, the teacher sees it in "اللي استلمته", and only the owner can undo it. *Done.* |
| **I**nformation disclosure | A shared report file shows too much | The teacher's file is built from the figures he was given, so it holds only his share. *Done.* |

### Exams, grades and notes (step 14)
| Type | Example | Control |
|---|---|---|
| **E**levation | A teacher grades another teacher's subject, or staff change a grade | Every write checks that the caller teaches the subject now; nobody else has a write path. *Done (pgTAP).* |
| **R**epudiation / **T**ampering | A grade is changed after the student saw it | A reason is mandatory, a trigger keeps the old grade, who and when, and publishing cannot be undone. *Done.* |
| **I**nformation disclosure | A student finds out the others' grades or the average | He reads through `student_exams` only, which returns his row and rank. In a very small group a rank still says something about the others; accepted with A82. *Done (pgTAP).* |
| **I**nformation disclosure | A private note reaches the student or the wrong staff | Hidden unless the teacher shares it; staff need a permission; the audit log never holds the text. *Done (pgTAP).* |

### Cashbox (step 15)
| Type | Example | Control |
|---|---|---|
| **T**ampering | Staff change yesterday's figures to hide missing cash | Closed days refuse every write; entries are undone by a second entry, never edited; reopening is for the owner and keeps the old figures. *Done (pgTAP).* |
| **R**epudiation | "I did not take that money" | Every entry, close and reopening carries the person and is audited. *Done.* |
| **T**ampering | Cash collected while somebody closes falls between two days | One lock for closing and posting. *Done (parallel test in CI).* |
| **E**levation | Staff with other permissions read the center's profit | All functions and tables need `cashbox.manage`. *Done (pgTAP).* |

### Dashboards (step 16)
| Type | Example | Control |
|---|---|---|
| **I**nformation disclosure | Staff with only `reports.view` see the center's income | Each part is built only for its permission; the rest is null. *Done (pgTAP).* |
| **I**nformation disclosure | Another person opens the kept answer on the phone | It lies in the encrypted store of the signed-in user, which is emptied at sign-out; the screen blocks screenshots. *Done.* |
| **R**epudiation | Somebody guesses passwords and the owner never knows | The dashboard shows logins locked in the last seven days. *Done.* |

### Guardian messages (step 17)
| Type | Example | Control |
|---|---|---|
| **I**nformation disclosure | A report about a child reaches somebody who did not agree, or an old number | Consent belongs to one number and is checked when queuing and when sending; a new number needs a new consent. *Done (pgTAP, end-to-end test).* |
| **S**poofing | Somebody calls the webhook to mark messages or stop a guardian's | Meta's HMAC over the raw body, compared in constant time; other phone number ids are ignored. *Done (contract test).* |
| **E**levation | Somebody calls the worker to send or read messages | A 256-bit key from Vault, checked by the database; the functions behind it are for `service_role` only. *Done (contract test).* |
| **D**enial of service | One center floods the queue | 300 a minute per center, centers served in turn. *Done (pgTAP).* |
| **R**epudiation | "You sent it without my consent" | Every consent and stop is kept with method, number and time; the log shows every message. *Done.* |
| **T**ampering | The bill does not match what was sent | The price is written on the message itself when WhatsApp accepts it, and the bill adds up those rows. *Done.* |
| **I**nformation disclosure | Names or phone numbers in logs | The functions log counts and a request id only. *Done.* |

`pg_net` keeps its answers in the schema `net`, which Supabase opens to every database role. It is not an exposed API schema, and our calls carry no personal data. *Accepted.*

### Platform billing (step 18)
| Type | Example | Control |
|---|---|---|
| **T**ampering | A center sells and cancels to keep the count low | A cancelled subscription still counts unless it was taken back within a day and nobody attended. *Done (pgTAP).* |
| **T**ampering | Somebody edits a sent invoice or its usage | Append-only tables, a trigger on billed months, and a nightly recount. *Done (pgTAP).* |
| **E**levation | An owner marks his own invoice as paid | Only the admin with TOTP records payments. *Done (pgTAP).* |
| **I**nformation disclosure | One center reads what another pays | Every owner function starts from his own center; another invoice id answers "not found". *Done (pgTAP).* |
| **R**epudiation | "I paid that" | Every payment has a number, a method, a time and the person, is audited, and is only ever reversed. *Done.* |
| **D**enial of service | A mistake in billing locks centers out | Nothing locks by itself; the admin sees a list and decides. *Done.* |

## Open risks
- `IDENTITY_PEPPER` loss or change orphans every login; keep it in the secrets manager and the restore runbook (P1-5).
- Legal review for Egypt PDPL (Law 151/2020) before launch — owner action.
- iOS flavor hardening not yet configured (needs macOS build host).
