import 'package:centers_app/app/bootstrap.dart';
import 'package:centers_app/app/public_router.dart';
import 'package:centers_app/core/config/app_flavor.dart';

/// Entrypoint of the public flavor. Must never import `features/admin/`.
Future<void> main() =>
    bootstrap(flavor: AppFlavor.public, routerProvider: publicRouterProvider);
