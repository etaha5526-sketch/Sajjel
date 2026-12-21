import 'package:centers_app/app/app.dart';
import 'package:centers_app/core/config/app_env.dart';
import 'package:centers_app/core/config/app_flavor.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

/// Shared startup for both entrypoints.
void bootstrap({required AppFlavor flavor, required GoRouter router}) {
  WidgetsFlutterBinding.ensureInitialized();
  final env = AppEnv.fromDefines();
  final problems = env.validate();
  if (problems.isNotEmpty) {
    // Fail fast on misconfigured staging/prod builds. Never print values.
    throw StateError('Invalid build configuration: ${problems.join('; ')}');
  }
  runApp(
    ProviderScope(
      overrides: [
        appEnvProvider.overrideWithValue(env),
        appFlavorProvider.overrideWithValue(flavor),
      ],
      child: CentersApp(router: router),
    ),
  );
}

final appEnvProvider = Provider<AppEnv>(
  (ref) => throw UnimplementedError('Overridden in bootstrap'),
);

final appFlavorProvider = Provider<AppFlavor>(
  (ref) => throw UnimplementedError('Overridden in bootstrap'),
);
