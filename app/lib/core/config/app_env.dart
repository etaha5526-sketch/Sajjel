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
  // No defaults: `dart fix` drops an argument equal to its default, and every
  // define looks empty to it. That once shipped an app that could not start.
  const new({
    required this.environment,
    required this.supabaseUrl,
    required this.supabasePublishableKey,
    required this.sentryDsn,
    required this.turnstileSiteKey,
    required this.turnstileOrigin,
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
    turnstileSiteKey: const String.fromEnvironment('TURNSTILE_SITE_KEY'),
    turnstileOrigin: const String.fromEnvironment('TURNSTILE_ORIGIN'),
  );

  final AppEnvironment environment;
  final String supabaseUrl;
  final String supabasePublishableKey;
  final String sentryDsn;

  /// Public Turnstile key, and the https origin registered for it. Empty on
  /// the local stack, where the server does not ask for a CAPTCHA.
  final String turnstileSiteKey;
  final String turnstileOrigin;

  bool get captchaEnabled => turnstileSiteKey.isNotEmpty;

  static final _siteKey = RegExp(r'^[0-9A-Za-z_-]+$');

  bool get isProd => environment == AppEnvironment.prod;

  /// Problems that must stop the app from starting. Every environment needs
  /// a backend since Phase 1 (sign-in).
  List<String> validate() => [
    if (supabaseUrl.isEmpty) 'SUPABASE_URL is missing',
    if (supabasePublishableKey.isEmpty) 'SUPABASE_PUBLISHABLE_KEY is missing',
    if (isProd && !supabaseUrl.startsWith('https://'))
      'SUPABASE_URL must use https in prod',
    // Hosted servers refuse signup and activation without a CAPTCHA token.
    if (supabaseUrl.startsWith('https://') && !captchaEnabled)
      'TURNSTILE_SITE_KEY is missing',
    if (captchaEnabled && !_siteKey.hasMatch(turnstileSiteKey))
      'TURNSTILE_SITE_KEY is malformed',
    if (captchaEnabled && !turnstileOrigin.startsWith('https://'))
      'TURNSTILE_ORIGIN must be an https origin',
    if (isProd && turnstileSiteKey.startsWith(RegExp('[123]x0000')))
      'TURNSTILE_SITE_KEY is a Cloudflare test key',
    // A secret key in the app is a critical leak (CLAUDE.md §3, §7).
    if (supabasePublishableKey.startsWith('sb_secret_'))
      'A secret key was given where the publishable key belongs',
  ];
}
