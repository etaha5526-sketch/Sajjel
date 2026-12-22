import 'dart:convert';
import 'dart:io';

import 'package:centers_app/core/config/app_env.dart';
import 'package:flutter_test/flutter_test.dart';

/// Checks that a build reads every value it is given. CI runs it with
/// `--dart-define-from-file=env/hosted.example.env.json`.
void main() {
  test(
    'a hosted build reads every define and may start',
    () {
      final file = File('env/hosted.example.env.json').readAsStringSync();
      final given = jsonDecode(file) as Map<String, Object?>;
      final env = AppEnv.fromDefines();
      expect({
        'APP_ENV': env.environment.name,
        'SUPABASE_URL': env.supabaseUrl,
        'SUPABASE_PUBLISHABLE_KEY': env.supabasePublishableKey,
        'SENTRY_DSN': env.sentryDsn,
        'TURNSTILE_SITE_KEY': env.turnstileSiteKey,
        'TURNSTILE_ORIGIN': env.turnstileOrigin,
      }, given);
      expect(env.validate(), isEmpty);
    },
    skip: const bool.hasEnvironment('SUPABASE_URL')
        ? false
        : 'needs --dart-define-from-file',
  );
}
