import 'package:centers_app/core/config/app_env.dart';
import 'package:flutter_test/flutter_test.dart';

AppEnv _env(
  AppEnvironment e, {
  String url = '',
  String key = '',
  String siteKey = '',
}) => AppEnv(
  environment: e,
  supabaseUrl: url,
  supabasePublishableKey: key,
  sentryDsn: '',
  turnstileSiteKey: siteKey,
  turnstileOrigin: siteKey.isEmpty ? '' : 'https://app.example.com',
);

void main() {
  test('parses environment names, defaulting to dev', () {
    expect(AppEnvironment.parse('prod'), AppEnvironment.prod);
    expect(AppEnvironment.parse('staging'), AppEnvironment.staging);
    expect(AppEnvironment.parse('anything'), AppEnvironment.dev);
  });

  test('every environment requires URL and key', () {
    expect(_env(AppEnvironment.dev).validate(), hasLength(2));
    expect(
      _env(
        AppEnvironment.dev,
        url: 'http://127.0.0.1:54321',
        key: 'sb_publishable_x',
      ).validate(),
      isEmpty,
    );
  });

  test('staging/prod require URL and key; prod requires https', () {
    expect(_env(AppEnvironment.staging).validate(), hasLength(2));
    expect(
      _env(
        AppEnvironment.prod,
        url: 'http://x.supabase.co',
        key: 'sb_publishable_x',
      ).validate(),
      ['SUPABASE_URL must use https in prod'],
    );
    expect(
      _env(
        AppEnvironment.prod,
        url: 'https://x.supabase.co',
        key: 'sb_publishable_x',
        siteKey: '0x4AAAexample',
      ).validate(),
      isEmpty,
    );
  });

  test('a secret key is always rejected', () {
    expect(
      _env(AppEnvironment.dev, key: 'sb_secret_abc').validate(),
      contains('A secret key was given where the publishable key belongs'),
    );
  });
}
