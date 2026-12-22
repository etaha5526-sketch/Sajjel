import 'package:centers_app/app/app.dart';
import 'package:centers_app/core/config/app_env.dart';
import 'package:centers_app/core/config/app_flavor.dart';
import 'package:centers_app/core/config/app_providers.dart';
import 'package:centers_app/core/security/biometrics.dart';
import 'package:centers_app/core/security/lock_store.dart';
import 'package:centers_app/core/security/platform_security.dart';
import 'package:centers_app/features/auth/presentation/auth_providers.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_auth_repository.dart';
import 'fake_security.dart';

/// Pumps the real app (router, theme, l10n) with a fake auth backend.
Future<AppLocalizations> pumpApp(
  WidgetTester tester,
  FakeAuthRepository repo,
  Provider<GoRouter> router, {
  double textScale = 1,
  AppFlavor flavor = AppFlavor.public,
  LockStore? lockStore,
  PlatformSecurity? platform,
  Biometrics? biometrics,
  List<Override> overrides = const [],
}) async {
  await tester.pumpWidget(
    MediaQuery(
      data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
      child: ProviderScope(
        overrides: [
          authRepositoryProvider.overrideWithValue(repo),
          appFlavorProvider.overrideWithValue(flavor),
          appEnvProvider.overrideWithValue(
            const AppEnv(
              environment: AppEnvironment.dev,
              supabaseUrl: 'http://127.0.0.1:54321',
              supabasePublishableKey: 'sb_publishable_x',
              sentryDsn: '',
            ),
          ),
          lockStoreProvider.overrideWithValue(lockStore ?? FakeLockStore()),
          platformSecurityProvider.overrideWithValue(
            platform ?? FakePlatformSecurity(),
          ),
          biometricsProvider.overrideWithValue(biometrics ?? FakeBiometrics()),
          // As if the app was used a moment ago, so a restored session opens.
          if (overrides.isEmpty)
            initialLockRecordProvider.overrideWithValue(
              LockRecord(
                userId: 'u-1',
                lastActive: DateTime.now(),
                biometric: false,
              ),
            ),
          ...overrides,
        ],
        child: CentersApp(routerProvider: router),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return await AppLocalizations.delegate.load(const Locale('ar'));
}

/// Scrolls [finder] into view, then taps it (long forms exceed the screen).
Future<void> tapOn(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
}
