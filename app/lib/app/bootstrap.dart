import 'package:centers_app/app/app.dart';
import 'package:centers_app/app/startup_error_app.dart';
import 'package:centers_app/core/config/app_env.dart';
import 'package:centers_app/core/config/app_flavor.dart';
import 'package:centers_app/core/config/app_providers.dart';
import 'package:centers_app/core/logging/app_log.dart';
import 'package:centers_app/core/security/lock_store.dart';
import 'package:centers_app/core/supabase/secure_session_storage.dart';
import 'package:centers_app/core/supabase/supabase_gateway.dart';
import 'package:centers_app/features/auth/data/supabase_auth_repository.dart';
import 'package:centers_app/features/auth/presentation/auth_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Shared startup for both entrypoints. The admin entrypoint adds its own
/// repositories through [overrides], so this file never imports admin code.
Future<void> bootstrap({
  required AppFlavor flavor,
  required Provider<GoRouter> routerProvider,
  List<Override> Function(SupabaseGateway gateway)? overrides,
}) async {
  WidgetsFlutterBinding.ensureInitialized();
  final env = AppEnv.fromDefines();
  final problems = env.validate();
  if (problems.isNotEmpty) {
    // Fail fast on misconfigured builds. The problems never hold values.
    debugPrint('Invalid build configuration: ${problems.join('; ')}');
    runApp(const StartupErrorApp(code: 'CONFIG'));
    return;
  }
  await AppLog.run(
    dsn: env.sentryDsn,
    environment: env.environment.name,
    app: () async {
      try {
        await _start(env, flavor, routerProvider, overrides);
      } on Object catch (e, stack) {
        AppLog.error(e, stack);
        runApp(const StartupErrorApp(code: 'START'));
      }
    },
  );
}

Future<void> _start(
  AppEnv env,
  AppFlavor flavor,
  Provider<GoRouter> routerProvider,
  List<Override> Function(SupabaseGateway gateway)? overrides,
) async {
  final supabase = await Supabase.initialize(
    url: env.supabaseUrl,
    publishableKey: env.supabasePublishableKey,
    authOptions: const FlutterAuthClientOptions(
      // Tokens live only in the Keystore/Keychain (CLAUDE.md §7).
      localStorage: SecureSessionStorage(),
      detectSessionInUri: false,
    ),
    debug: false,
  );
  final gateway = SupabaseGateway(supabase.client);
  final lockRecord = await const SecureLockStore().read();
  runApp(
    ProviderScope(
      overrides: [
        appEnvProvider.overrideWithValue(env),
        appFlavorProvider.overrideWithValue(flavor),
        initialLockRecordProvider.overrideWithValue(lockRecord),
        authRepositoryProvider.overrideWithValue(
          SupabaseAuthRepository(gateway),
        ),
        ...?overrides?.call(gateway),
      ],
      child: CentersApp(routerProvider: routerProvider),
    ),
  );
}
