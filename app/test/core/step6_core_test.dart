import 'package:centers_app/core/config/app_env.dart';
import 'package:centers_app/core/error/failure.dart';
import 'package:centers_app/core/logging/app_log.dart';
import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/core/time/center_time.dart';
import 'package:centers_app/core/widgets/async_result_view.dart';
import 'package:centers_app/core/widgets/motion.dart';
import 'package:centers_app/features/auth/domain/password_hints.dart';
import 'package:centers_app/features/auth/presentation/widgets/captcha.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

void main() {
  group('CenterTime (Cairo)', () {
    final cairo = CenterTime();

    test('business date rolls over at Cairo midnight, winter and summer', () {
      expect(
        cairo.businessDate(DateTime.utc(2027, 1, 10, 21, 59)),
        '2027-01-10',
      );
      expect(cairo.businessDate(DateTime.utc(2027, 1, 10, 22)), '2027-01-11');
      expect(
        cairo.businessDate(DateTime.utc(2027, 7, 10, 20, 59)),
        '2027-07-10',
      );
      expect(cairo.businessDate(DateTime.utc(2027, 7, 10, 21)), '2027-07-11');
    });

    test('wall-clock time becomes the right instant in both seasons', () {
      expect(cairo.instant(2027, 1, 10, 16), DateTime.utc(2027, 1, 10, 14));
      expect(cairo.instant(2027, 7, 10, 16), DateTime.utc(2027, 7, 10, 13));
    });

    test('formats in Arabic and English', () async {
      await initializeDateFormatting('ar');
      await initializeDateFormatting('en');
      final t = DateTime.utc(2027, 1, 10, 14);
      expect(cairo.time(t, 'en'), contains('4:00'));
      expect(cairo.date(t, 'ar'), contains('يناير'));
    });
  });

  group('password strength', () {
    test('grows with length and variety; runs do not count', () {
      expect(passwordStrength('abc'), PasswordStrength.weak);
      expect(
        passwordStrength('01011112222', identity: ['01011112222']),
        PasswordStrength.weak,
      );
      expect(passwordStrength('aaaabbbbcccc'), PasswordStrength.weak);
      expect(passwordStrength('mango-tree'), PasswordStrength.fair);
      expect(passwordStrength('Mango-tree-river-7'), PasswordStrength.strong);
    });
  });

  test('error reports carry no personal data', () {
    final event = SentryEvent(
      user: SentryUser(id: 'u-1', email: 'a@example.com'),
      serverName: 'phone',
      request: SentryRequest(url: 'https://example.com/?phone=0100'),
      breadcrumbs: [Breadcrumb(message: 'typed 0100')],
      exceptions: [
        SentryException(type: 'FormatException', value: 'Mona 0100'),
      ],
    );
    final out = AppLog.scrub(event);
    expect(out.user, isNull);
    expect(out.request, isNull);
    expect(out.serverName, isNull);
    expect(out.breadcrumbs, isNull);
    expect(out.exceptions!.single.type, 'FormatException');
    expect(out.toJson().toString(), isNot(contains('0100')));
  });

  group('captcha', () {
    AppEnv env({
      String url = 'https://x.supabase.co',
      String key = '1x00000000000000000000AA',
      String origin = 'https://app.example.com',
      AppEnvironment environment = AppEnvironment.dev,
    }) => AppEnv(
      environment: environment,
      supabaseUrl: url,
      supabasePublishableKey: 'sb_publishable_x',
      sentryDsn: '',
      turnstileSiteKey: key,
      turnstileOrigin: origin,
    );

    test('configuration is checked', () {
      expect(env().validate(), isEmpty);
      expect(env(key: '').validate(), isNotEmpty, reason: 'hosted needs it');
      expect(env(key: "x');alert(1)//").validate(), isNotEmpty);
      expect(env(origin: 'http://a').validate(), isNotEmpty);
      expect(
        env(environment: AppEnvironment.prod).validate(),
        contains(contains('test key')),
      );
      expect(
        env(url: 'http://10.0.2.2:54321', key: '', origin: '').validate(),
        isEmpty,
        reason: 'local stack',
      );
    });

    test('the web view cannot leave the challenge', () {
      expect(captchaMayOpen('https://app.example.com/', env()), isTrue);
      expect(
        captchaMayOpen('https://challenges.cloudflare.com/x', env()),
        isTrue,
      );
      expect(captchaMayOpen('https://evil.example', env()), isFalse);
      expect(captchaMayOpen('http://app.example.com/', env()), isFalse);
      expect(
        captchaMayOpen('https://challenges.cloudflare.com.evil.io', env()),
        isFalse,
      );
    });

    test('a token is used once', () {
      final c = CaptchaController()..solved('t');
      expect(c.token, 't');
      c.reset();
      expect(c.token, isNull);
      expect(c.round, 1);
    });
  });

  group('AsyncResultView', () {
    Future<void> show(
      WidgetTester tester,
      AsyncValue<Result<List<int>>> value, {
      VoidCallback? onRetry,
    }) => tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: AsyncResultView(
            value: value,
            onRetry: onRetry ?? () {},
            isEmpty: (d) => d.isEmpty,
            builder: (_, d) => Text('data $d'),
          ),
        ),
      ),
    );

    testWidgets('loading, data, empty, error with retry', (tester) async {
      await show(tester, const AsyncLoading());
      expect(find.byType(Skeleton), findsOneWidget);
      await show(tester, const AsyncData(Ok([1])));
      expect(find.text('data [1]'), findsOneWidget);
      await show(tester, const AsyncData(Ok([])));
      expect(find.byType(EmptyView), findsOneWidget);
      var retried = 0;
      await show(
        tester,
        const AsyncData(Err(NetworkFailure())),
        onRetry: () => retried++,
      );
      await tester.tap(find.byType(OutlinedButton));
      expect(retried, 1);
      await show(tester, AsyncError(Exception('x'), StackTrace.empty));
      expect(find.byType(ErrorView), findsOneWidget);
    });
  });
}
