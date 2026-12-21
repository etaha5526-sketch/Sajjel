/// Environment config injected at build time with
/// `--dart-define-from-file=env/<env>.env.json` (ADR-0003).
///
/// Only PUBLIC values are allowed here. Secret/service keys must never reach
/// the app.
enum AppEnvironment {
  dev,
  staging,
  prod;

  static AppEnvironment parse(String value) => switch (value) {
    'prod' => AppEnvironment.prod,
    'staging' => AppEnvironment.staging,
    _ => AppEnvironment.dev,
  };
}

final class AppEnv {
  const new({
    required this.environment,
    required this.supabaseUrl,
    required this.supabasePublishableKey,
    required this.sentryDsn,
  });

  factory fromDefines() => AppEnv(
    environment: AppEnvironment.parse(
      const String.fromEnvironment('APP_ENV', defaultValue: 'dev'),
    ),
    supabaseUrl: const String.fromEnvironment('SUPABASE_URL'),
    supabasePublishableKey: const String.fromEnvironment(
      'SUPABASE_PUBLISHABLE_KEY',
    ),
    sentryDsn: const String.fromEnvironment('SENTRY_DSN'),
  );

  final AppEnvironment environment;
  final String supabaseUrl;
  final String supabasePublishableKey;
  final String sentryDsn;

  bool get isProd => environment == AppEnvironment.prod;

  /// Problems that must stop a non-dev build from starting.
  List<String> validate() => [
    if (environment != AppEnvironment.dev && supabaseUrl.isEmpty)
      'SUPABASE_URL is missing',
    if (environment != AppEnvironment.dev && supabasePublishableKey.isEmpty)
      'SUPABASE_PUBLISHABLE_KEY is missing',
    if (isProd && !supabaseUrl.startsWith('https://'))
      'SUPABASE_URL must use https in prod',
    // A secret key in the app is a critical leak (CLAUDE.md §3, §7).
    if (supabasePublishableKey.startsWith('sb_secret_'))
      'A secret key was given where the publishable key belongs',
  ];
}
