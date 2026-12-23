# Renaming the app

The product name is temporary. The code name `centers_app` is used for packages and bundle ids.

## Change only the display name (safe, any time)
1. Edit `app/lib/core/config/app_branding.dart` (Arabic name, English name, tagline, and `markSvg`, the symbol on printed cards).
2. Edit `app_name` in `app/android/app/src/public/res/values/strings.xml` and `app/android/app/src/admin/res/values/strings.xml`.
3. iOS: edit `CFBundleDisplayName` in `app/ios/Runner/Info.plist` (moves to per-flavor xcconfigs when iOS flavors are configured).
4. The logo is the name drawn, so a new name needs new images: everything under "Copies outside the tokens" in `docs/BRAND.md`, and the sources in `docs/brand/`. The colors and the font can stay.
5. Run the tests.

## Change package / bundle ids (only before the first store release)
1. Choose the final reverse-domain id.
2. Update `namespace` and `applicationId` in `app/android/app/build.gradle.kts`.
3. Move `app/android/app/src/main/kotlin/...` to the new package path and update the `package` line.
4. Update the iOS bundle identifier in each xcconfig.
5. Update `name:` in `app/pubspec.yaml` only if the Dart package should also change, then fix imports.
6. Record the change in `docs/DECISIONS.md`.

After a store release, the application id must never change.
