import 'package:centers_app/app/app.dart';
import 'package:centers_app/core/config/app_env.dart';
import 'package:centers_app/core/config/app_flavor.dart';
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
  runApp(
    ProviderScope(
      overrides: [
        appEnvProvider.overrideWithValue(env),
        appFlavorProvider.overrideWithValue(flavor),
        authRepositoryProvider.overrideWithValue(
          SupabaseAuthRepository(supabase.client),
        ),
      ],
      child: CentersApp(routerProvider: routerProvider),
    ),
  );
}

final appEnvProvider = Provider<AppEnv>(
  (ref) => throw UnimplementedError('Overridden in bootstrap'),
);

final appFlavorProvider = Provider<AppFlavor>(
  (ref) => throw UnimplementedError('Overridden in bootstrap'),
);
