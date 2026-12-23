# Known limitations

Honest list for whoever decides about the launch. Open issue numbers are in `PROGRESS.md`.

## Not proven yet
- **Hosted performance.** The targets were met on one local machine, not on a hosted project with real network distance (P0-5).
- **Real phones.** Speed, scanning, printing and offline work were checked by tests and an emulator, not on low-end phones. The cold start target of 2.5 s is not measured.
- **Point-in-time recovery.** The drill restored a full copy. Going back to a chosen minute needs the paid plan.
- **WhatsApp.** Sending was tested against a stand-in for Meta, never the real service. A guardian who hides his number behind a WhatsApp username may not be recognized when he writes "إيقاف"; the center can record it by hand.
- **Legal.** The privacy policy, the terms and the contracts were not read by a lawyer.

## By design for the first version
- Android only until the iOS work is done (P0-1).
- One currency (EGP) and Egypt's time zone rules.
- Students, guardians and money are read online; only attendance is recorded offline.
- Guardians have no account; they get messages.
- AI calls are not built; the switch does nothing yet.
- The copy of a center's data holds students, guardians, subscriptions, payments, attendance and grades. Cash box and teacher accounts are exported from their own pages.
- Deleting an account removes the login and what belongs to it. Records of the center stay until the center removes them, and its username is not given out again.
- No certificate pinning (ADR-0005).

## Accepted risks
See the findings marked "accepted" in `SECURITY_REVIEW.md`. Also: the admin account can read the data of every center. That must be in the contracts, and each opened student file is audited.
