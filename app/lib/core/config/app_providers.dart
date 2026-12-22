import 'package:centers_app/core/config/app_env.dart';
import 'package:centers_app/core/config/app_flavor.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

final appEnvProvider = Provider<AppEnv>(
  (ref) => throw UnimplementedError('Overridden in bootstrap'),
);

final appFlavorProvider = Provider<AppFlavor>(
  (ref) => throw UnimplementedError('Overridden in bootstrap'),
);
