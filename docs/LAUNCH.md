# Launch plan

Target: October 2027. Checked 2026-12-24; rules of others change, so look again at every date. Nothing is bought before its line here.

## Calendar
| When | What | Who | Cost |
|---|---|---|---|
| **Now to March 2027** | Lawyer: Law 151/2020 (questions below), contract with the centers, privacy policy and terms | Owner | Lawyer |
| Now to March | Final name: official trademark search, then registration. Everything printed or published waits for it | Owner | Fees |
| Now to March | Decide who the developer is: a person, or a registered company | Owner | |
| Now to March | Use the app on a real phone, then with one friendly center and invented data | Owner | Free |
| April to May | Meta business account, number and the four texts. Verification can take weeks | Owner | Per message |
| April to May | Google Play account under the final name | Owner | One fee |
| By June | iOS: decide whether to launch with Android only (recommended) | Owner | Apple's yearly fee if yes |
| July to August | Paid organization, `staging`: load at 3 times the target, recovery to a point in time, alerts, the security sweep | Dev | About 40 to 65 USD, once |
| August | Upload key, Turnstile keys, Sentry | Owner + Dev | Free plans |
| Early September | `prod` made and checked. Closed test: at least 12 people for 14 days in a row | Both | Paid plan starts, with point-in-time recovery |
| Mid September | Pilot: 1 or 2 real centers for two weeks, one month-end included if possible | Both | |
| Late September | Look at the target API level, send to Google for review | Dev | |
| **October** | Open to everybody in steps: 10%, 50%, 100% | Both | |

## Questions for the lawyer
The executive regulations of Law 151/2020 were published in November 2025 with one year to comply. That year ended around 1 November 2026 (sources differ on the day), so the rules apply from the first real student. Ask, with the official text at hand:
1. Which license or permit do we need as the one who processes data for centers, and which does each center need?
2. The data is stored in the European Union (Ireland). Does that need a permit, or must it be in Egypt? **An answer of "Egypt" changes the hosting, so ask this first.**
3. Students are mostly under 18. Whose consent is needed, in which form, and who keeps the proof?
4. Do we need a data protection officer, and within how many hours is a breach reported?
5. The platform admin can open the data of a center. What must the contract say?
6. After an account is deleted, name, receipts, attendance and grades stay with the center. Is that allowed, and for how long?
7. Messages to guardians on WhatsApp: is the recorded consent enough?

Read so far: [Baker McKenzie, January 2026](https://www.bakermckenzie.com/-/media/files/insight/publications/2026/01/egypt--important-data-protection-update.pdf). This list is not legal advice.

## Gates
All must be yes on the day. One no moves the date.

| Gate | Proof | Now |
|---|---|---|
| Lawyer answered, texts and contract final | Written answer | No |
| Name final, application id fixed (`RENAME.md`) | ADR | No |
| Load at 3 times the target on staging | `PERF_BASELINE.md` | No, one machine only |
| Recovery to a point in time | RUNBOOK, drill table | No, full copy only |
| Security sweep on staging, no open finding | `SECURITY_REVIEW.md` | On dev and local |
| `check-hosted.sql` on prod all ok, advisors read | Deployments row | Script ready |
| Alerts reached a phone | RUNBOOK, Alerts | No |
| Real phones: a cheap one and a new one | `RELEASE.md`, every release | No |
| Real WhatsApp messages, "إيقاف" included | Test center | No |
| Signed file from the workflow `Release` | Run on `prod` | Rehearsal only |
| Public pages open without signing in | Links in the store form | Pages ready, not published |
| Pilot centers sign that the money matched their own books | Their word in writing | No |

## Making production
1. Owner: the paid organization and the project `prod`, in the region the lawyer accepted. Turn on point-in-time recovery.
2. Owner: function secrets, with a **new** `IDENTITY_PEPPER` that is not the one of dev. Keep a copy in the password manager.
3. Dev: migrations, functions and Auth settings (RUNBOOK), first admin, then `check-hosted.sql`.
4. No data moves from dev. Centers start empty, or with their own Excel file.
5. Owner: variables and secrets of the GitHub environment `prod` (`RELEASE.md`).

## Launch day
1. Start on a quiet weekday morning, never on the first days of a month.
2. Workflow `Release` with `prod`; upload; 10%.
3. Sign in as each role on a real phone. Scan, sell, print, close the cashbox in a demo center.
4. Watch errors, sign-in failures and the database for two hours, then at noon and at closing time.
5. Go on to 50% after two quiet days, to 100% after four more.

**Stop the rollout** at once if: a person sees another center's data, money does not add up, more than 1% of sessions crash, or sign-in fails for a center. Then RUNBOOK, "Incidents".

## The first month
- Every day: "مشاكل المراجعة الليلية", errors, messages that failed. Every week: `check-hosted.sql`, deletion requests, database size.
- Add centers a few at a time; look at the load before each group.
- On the 5th of the next month: check the first invoices by hand before the centers see a deadline.
- After 30 days: a restore drill from the real backup into an empty project, then delete that project.
