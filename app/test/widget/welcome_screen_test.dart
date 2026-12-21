import 'package:centers_app/app/app.dart';
import 'package:centers_app/app/public_router.dart';
import 'package:centers_app/core/config/app_branding.dart';
import 'package:centers_app/core/error/failure.dart';
import 'package:centers_app/core/error/failure_message.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('public app opens in Arabic, RTL, with the branded name', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(child: CentersApp(router: buildPublicRouter())),
    );
    await tester.pumpAndSettle();

    final l10n = await AppLocalizations.delegate.load(const Locale('ar'));
    expect(find.text(l10n.welcomeTitle(AppBranding.nameAr)), findsOneWidget);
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
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(textScaler: TextScaler.linear(2)),
        child: ProviderScope(child: CentersApp(router: buildPublicRouter())),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
