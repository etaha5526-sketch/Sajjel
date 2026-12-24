# Release checklist

Nothing here is done by itself; every line needs a person. Status: 2026-12-23.

## Android signing (P0-2)
A release is signed with the upload key when `app/android/key.properties` exists. Without the file the debug key is used, which no store accepts. Neither the file nor the key is ever in git.

1. Make the key once, on a trusted computer:
```bash
keytool -genkeypair -v -keystore upload.jks -alias upload -keyalg RSA -keysize 4096 -validity 10000
```
2. Keep the key and its password in a password manager and in one more place. With Play App Signing a lost upload key can be replaced; a lost app signing key cannot, so let Google keep that one.
3. Copy `upload.jks` to `app/android/` and write `app/android/key.properties`:
```
storeFile=upload.jks
storePassword=...
keyAlias=upload
keyPassword=...
```
4. Build:
```bash
cd app && flutter build appbundle --release --flavor public -t lib/main_public.dart --dart-define-from-file=env/prod.env.json --obfuscate --split-debug-info=build/debug-info
```
5. Check that it is not signed with the debug key:
```bash
keytool -printcert -jarfile app/build/app/outputs/bundle/publicRelease/app-public-release.aab
```
6. Keep `build/debug-info` of every release: without it crash reports cannot be read.

Without a Flutter setup: run the workflow **Release** by hand from `main`.
- `rehearsal` builds with a key that is made and thrown away in the job, and proves that the signature is the upload key. Run it after every change to the Android build.
- `staging` and `prod` are GitHub environments. Each holds the secrets `UPLOAD_KEYSTORE_BASE64` and `UPLOAD_KEY_PASSWORD` and the variables `SUPABASE_URL`, `SUPABASE_PUBLISHABLE_KEY`, `SENTRY_DSN`, `TURNSTILE_SITE_KEY`, `TURNSTILE_ORIGIN`. Limit both to the branch `main` and ask for the owner's approval on `prod`. The result, with the debug info, is encrypted to a one-time key like the test APKs.

The admin app never goes to a store. It is built the same way with `--flavor admin` and handed over privately.

## Before the first upload
| Item | State |
|---|---|
| Final name and application id (`docs/RENAME.md`). **The id can never change after the first upload.** | Owner |
| Trademark check of the name | Owner |
| Production project, secrets, Turnstile keys, Sentry DSN (RUNBOOK) | Open (P0-5) |
| Upload key | Owner, as above |
| Privacy policy and terms: in the app (`app/assets/legal/`), drafts until a lawyer has read them (P0-7) | Draft |
| The same two texts on a public web page, with a way to reach us and to ask for account deletion without the app. Both stores ask for the links. | `site/build.py` makes the pages; missing: the contact, the lawyer, a place to put them |
| Account deletion inside the app | Done: account menu, "حذف الحساب" (ADR-0042) |
| iOS flavors and hardening (P0-1); needs a Mac | Open |

## Google Play listing
| Item | Notes |
|---|---|
| Name (30 characters), short text (80), full text (4000), Arabic first | Draft: `docs/store/listing-ar.md` |
| Icon 512×512, feature graphic 1024×500, at least 2 phone screenshots | From `docs/brand/`; screenshots with invented data only |
| Category | Education |
| Sign-in for the reviewers | One student, one teacher and one center account in a demo center, never real data |
| Data safety form | Collected: name, phone, user ids, app activity (attendance, grades), purchases recorded by the center, crash logs. Not sold, not shared for advertising. Encrypted in transit. Deletion can be asked for. Processors: Supabase, Meta (WhatsApp), Cloudflare, Sentry |
| Target audience | Students are partly under 18. Declare 13 and older unless the owner decides to serve younger children; below 13 the Families rules apply |
| Content rating, ads (none), government app (no) | Forms in the console |
| Permissions | Camera (scan cards), notifications if ever added. No location, contacts or storage |
| Closed test first | A personal account made after 13 November 2023 needs 12 testers opted in for 14 days in a row before it may publish ([rule](https://support.google.com/googleplay/android-developer/answer/14151465)) |
| Target API level | Raised every August. Check the [current rule](https://support.google.com/googleplay/android-developer/answer/11926878) in September 2027, just before the release |
| Admin app outside the store | From 2027 Android asks for a verified developer for such apps too ([rule](https://developer.android.com/developer-verification)). Register the admin app's id and key with the same account |

## App Store listing
Same texts, plus: privacy "nutrition" labels with the same answers, export compliance (standard encryption only), screenshots per device size, camera reason in Arabic. Centers pay the platform outside the app for a business service, and nothing is sold inside it: say so in the review notes.

## Every release
1. All CI jobs green on the exact commit.
2. Staging first: migrations, functions, smoke test (RUNBOOK), then the load test and the security sweep if the database changed.
3. Try on a real phone: sign in as each role, scan, sell, close the day, one offline scan, update over the previous version.
4. Production: migrations, functions, smoke test, then the app at 10%, 50% and 100% over a few days while watching errors.
5. Write a row in the Deployments table of `PROGRESS.md`.

## Size budget
The file with all three processor types stays under 100 MB (CI fails above it). A phone gets one processor type only, about a third.

## Accessibility
`accessibility_test.dart` checks the main pages of every role: targets of 48dp, a name for every button, text contrast. `theme_contrast_test.dart` checks the colors, and the widget tests run the forms with text twice as large. Still to do by hand on a phone: one pass with TalkBack through signing in, scanning and selling.
