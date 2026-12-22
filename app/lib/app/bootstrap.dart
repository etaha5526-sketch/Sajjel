import 'package:centers_app/app/app.dart';
import 'package:centers_app/core/config/app_env.dart';
import 'package:centers_app/core/config/app_flavor.dart';
import 'package:centers_app/core/config/app_providers.dart';
import 'package:centers_app/core/logging/app_log.dart';
import 'package:centers_app/core/security/lock_store.dart';
import 'package:centers_app/core/supabase/secure_session_storage.dart';
import 'package:centers_app/features/auth/data/supabase_auth_repository.dart';
import 'package:centers_app/features/auth/presentation/auth_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Shared startup for both entrypoints.
Future<void> bootstrap({
  required AppFlavor flavor,
  required Provider<GoRouter> routerProvider,
}) async {
  WidgetsFlutterBinding.ensureInitialized();
  final env = AppEnv.fromDefines();
  final problems = env.validate();
  if (problems.isNotEmpty) {
    // Fail fast on misconfigured builds. Never print values.
    throw StateError('Invalid build configuration: ${problems.join('; ')}');
  }
  await AppLog.run(
    dsn: env.sentryDsn,
    environment: env.environment.name,
    app: () => _start(env, flavor, routerProvider),
  );
}

Future<void> _start(
  AppEnv env,
  AppFlavor flavor,
  Provider<GoRouter> routerProvider,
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
  final lockRecord = await const SecureLockStore().read();
  runApp(
    ProviderScope(
      overrides: [
        appEnvProvider.overrideWithValue(env),
        appFlavorProvider.overrideWithValue(flavor),
        initialLockRecordProvider.overrideWithValue(lockRecord),
        authRepositoryProvider.overrideWithValue(
          SupabaseAuthRepository(supabase.client),
        ),
      ],
      child: CentersApp(routerProvider: routerProvider),
    ),
  );
}
