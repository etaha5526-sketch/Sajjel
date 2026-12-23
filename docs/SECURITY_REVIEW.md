# Security review (roadmap step 19)

First pass: 2026-12-23, against the local stack and the hosted `dev` project. It is repeated on staging before launch. Threats and controls: `THREAT_MODEL.md`.

## Findings
| Id | Severity | Finding | State |
|---|---|---|---|
| SR-1 | High | Supabase Auth lets any signed-in user set a new password (`PUT /auth/v1/user`) without the old one, past our policy, audit and sign-out of other devices. A borrowed or stolen session was enough to take the account over. Proven locally. | Fixed: a trigger on `auth.users` refuses every password or login change without a one-time permit that only our Edge Functions can give (ADR-0041). Tested in pgTAP and end to end. |
| SR-2 | High (availability) | Limits per address were too tight for shared addresses. Mobile networks and a center's Wi-Fi put many phones behind one: the eleventh student who activated within an hour was locked out, for up to a day. | Fixed: only failures count per address, 100 before a lock of at most 15 minutes. Accounts keep their own limit (A14). |
| SR-3 | High (availability) | When Auth refuses a token refresh because the address is busy (429), the auth library signs the user out. | Fixed: the app hands it to the library as "try again later". The Auth limit must also be raised in each hosted project (RUNBOOK). |
| SR-4 | Low | A busy or failing Auth server was reported as a wrong password and counted against the account. | Fixed. |
| SR-5 | Low, accepted | Somebody who knows a username or student number can lock that login for a while by failing on purpose (5 minutes, doubling up to a day). People already signed in are not affected. | Accepted: the alternative is unlimited guessing. The owner sees lockouts on the dashboard. |
| SR-6 | Low, accepted | "Must change password" is enforced by the app, not by the database: somebody with a temporary password and his own client could keep using it. | Accepted: it gives him nothing he does not have. |

## Attempts
| Attack | How | Result |
|---|---|---|
| Reading or changing another center by id (IDOR) | `supabase/scripts/test-isolation.sh`: every function the app may call, as owner, staff, teacher, invited teacher, student and admin without TOTP, with another center's ids one at a time and all together; every table read directly. In CI; a function it cannot reach fails the run. | 1,776 calls, nothing read or written. The sweep was proven to catch a leaking function, a writing function and an open policy. The only name shown is the one behind a Teacher ID, as specified. |
| Role escalation | Same sweep; pgTAP role matrices | A student gets answers from six functions about himself only. Admin functions refuse the password without TOTP. |
| Taking over an account from a session | `PUT /auth/v1/user` with password, current password, email | SR-1, now refused |
| Sign-up, anonymous sign-in, magic link, recovery | Auth API directly | Sign-up and anonymous are off; mails go to `.invalid` addresses and cannot arrive |
| Changing the sender's address to escape limits | Forged `X-Forwarded-For`, `CF-Connecting-IP`, `Sb-Forwarded-For` and others on `dev` | The platform replaces the first and the last and refuses the second; we read the first hop only |
| Account enumeration | Unknown user against wrong password | Same answer and minimum time |
| Forged or changed tokens | Wrong signature, role changed, `alg: none` | Refused (401), see below |
| Replayed offline attendance, forged cards | pgTAP `090`, `100`; concurrency scripts | Counted once; unknown cards are refused |
| Forged WhatsApp notices, calling the worker | Contract tests | 401 and 403 |
| Files | Storage has no buckets and no policies | Nothing to reach |

## CLAUDE.md §7, item by item
| Requirement | Evidence |
|---|---|
| RLS everywhere, default deny, tested | `001_guards`, role matrices, the sweep |
| `SECURITY DEFINER` rules | `001_guards`; the advisor's six "mutable search path" warnings are the cron procedures, which must commit between centers and are callable by nobody else |
| Edge Functions: validation, authorization, no secrets in logs, timeouts, no wildcard CORS | `_shared/http.ts`, contract tests. `verify_jwt` is off and checked in code (ADR-0015) |
| Private storage | No files are stored |
| Secrets | gitleaks over the whole history in CI; keys only in function secrets and Vault |
| Audit log append-only | `010`, `001_guards` |
| Backups and restore | Drill in `RUNBOOK.md`; point-in-time recovery needs the paid plan: open |
| Separate environments | `dev` only so far: open |
| Tokens in secure storage, encrypted offline database | ADR-0016, ADR-0030 |
| Obfuscation, R8, no backup, no cleartext | CI builds with both; manifest and network config |
| Screenshot protection, idle lock, root check | ADR-0025; iOS open (P0-1) |
| Certificate pinning | Not used (ADR-0005) |
| No advertising or analytics SDK | `pubspec.yaml`; crash reports are scrubbed and off without a DSN |
| Threat model, secret scan, dependency audit, SAST, lint | CI |
| Leaked-password protection | Needs the paid plan; a local blocklist works meanwhile: open |

## Before launch
1. Repeat the sweep and the Auth attempts on staging.
2. Real Turnstile keys, leaked-password protection, Auth limits (RUNBOOK).
3. Legal review for Law 151/2020.
