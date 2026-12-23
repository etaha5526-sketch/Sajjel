import 'package:centers_app/app/public_router.dart';
import 'package:centers_app/core/config/app_branding.dart';
import 'package:centers_app/core/error/failure.dart';
import 'package:centers_app/core/error/failure_message.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_auth_repository.dart';
import '../support/pump_app.dart';

void main() {
  testWidgets('public app opens in Arabic, RTL, with the branded name', (
    tester,
  ) async {
    final l10n = await pumpApp(
      tester,
      FakeAuthRepository(),
      publicRouterProvider,
    );
    expect(
      find.bySemanticsLabel(l10n.welcomeTitle(AppBranding.nameAr)),
      findsOneWidget,
    );
    // The logo file is there: a missing one shows no picture.
    expect(tester.takeException(), isNull);
    expect(find.text(AppBranding.taglineAr), findsOneWidget);
    final context = tester.element(find.byType(Scaffold));
    expect(Directionality.of(context), TextDirection.rtl);
    expect(Localizations.localeOf(context).languageCode, 'ar');
  });

  testWidgets('every failure has a non-empty Arabic and English message', (
    tester,
  ) async {
    const failures = <Failure>[
      NetworkFailure(),
      UnauthorizedFailure(),
      NotFoundFailure(),
      ValidationFailure(),
      ConflictFailure(),
      RateLimitedFailure(),
      InvalidCredentialsFailure(),
      WeakPasswordFailure(),
      WeakPasswordFailure(reason: 'too_short'),
      WeakPasswordFailure(reason: 'too_long'),
      WeakPasswordFailure(reason: 'too_common'),
      WeakPasswordFailure(reason: 'matches_identity'),
      WeakPasswordFailure(reason: 'too_simple'),
      WeakPasswordFailure(reason: 'same_as_old'),
      UsernameTakenFailure(),
      CaptchaFailure(),
      UnexpectedFailure(),
    ];
    for (final locale in AppLocalizations.supportedLocales) {
      final l10n = await AppLocalizations.delegate.load(locale);
      final messages = failures.map((f) => failureMessage(l10n, f)).toList();
      expect(messages.every((m) => m.isNotEmpty), isTrue);
      expect(messages.toSet(), hasLength(failures.length));
    }
  });

  testWidgets('layout survives large system text scaling', (tester) async {
    await pumpApp(
      tester,
      FakeAuthRepository(),
      publicRouterProvider,
      textScale: 2,
    );
    expect(tester.takeException(), isNull);
  });
}
