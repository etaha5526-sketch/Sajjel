import 'package:centers_app/app/app.dart';
import 'package:centers_app/app/startup_error_app.dart';
import 'package:centers_app/core/config/app_env.dart';
import 'package:centers_app/core/config/app_flavor.dart';
import 'package:centers_app/core/config/app_providers.dart';
import 'package:centers_app/core/logging/app_log.dart';
import 'package:centers_app/core/offline/local_store.dart';
import 'package:centers_app/core/security/lock_store.dart';
import 'package:centers_app/core/supabase/patient_client.dart';
import 'package:centers_app/core/supabase/secure_session_storage.dart';
import 'package:centers_app/core/supabase/supabase_gateway.dart';
import 'package:centers_app/features/auth/data/supabase_auth_repository.dart';
import 'package:centers_app/features/auth/presentation/auth_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// The entrypoint's own repositories. The store is null when the flavor or the
/// phone keeps no data.
typedef AppOverrides = List<Override> Function(
  SupabaseGateway gateway,
  LocalStore? store,
);

/// Shared startup for both entrypoints. The admin entrypoint adds its own
/// repositories through [overrides], so this file never imports admin code.
Future<void> bootstrap({
  required AppFlavor flavor,
  required Provider<GoRouter> routerProvider,
  AppOverrides? overrides,
  bool offline = false,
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
        await _start(env, flavor, routerProvider, overrides, offline: offline);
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
  AppOverrides? overrides, {
  required bool offline,
}) async {
  final client = await connect(env);
  final store = offline
      ? await LocalStore.open(() => client.auth.currentUser?.id)
      : null;
  if (store != null) {
    client.auth.onAuthStateChange.listen((s) {
      if (s.event == AuthChangeEvent.signedOut ||
          s.event == AuthChangeEvent.signedIn) {
        store.forgetOthers();
      }
    }, onError: (_) {});
  }
  final gateway = SupabaseGateway(client, cache: store);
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
        ...?overrides?.call(gateway, store),
      ],
      child: CentersApp(routerProvider: routerProvider),
    ),
  );
}

/// The server connection of this isolate, with the stored session.
Future<SupabaseClient> connect(AppEnv env) async {
  final supabase = await Supabase.initialize(
    url: env.supabaseUrl,
    publishableKey: env.supabasePublishableKey,
    httpClient: PatientClient(),
    authOptions: const FlutterAuthClientOptions(
      // Tokens live only in the Keystore/Keychain (CLAUDE.md §7).
      localStorage: SecureSessionStorage(),
      detectSessionInUri: false,
    ),
    debug: false,
  );
  return supabase.client;
}
