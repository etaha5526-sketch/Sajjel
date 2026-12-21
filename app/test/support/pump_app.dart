import 'package:centers_app/app/app.dart';
import 'package:centers_app/features/auth/presentation/auth_providers.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_auth_repository.dart';

/// Pumps the real app (router, theme, l10n) with a fake auth backend.
Future<AppLocalizations> pumpApp(
  WidgetTester tester,
  FakeAuthRepository repo,
  Provider<GoRouter> router, {
  double textScale = 1,
}) async {
  await tester.pumpWidget(
    MediaQuery(
      data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
      child: ProviderScope(
        overrides: [authRepositoryProvider.overrideWithValue(repo)],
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
