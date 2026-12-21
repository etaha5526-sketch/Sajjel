import 'package:centers_app/app/bootstrap.dart';
import 'package:centers_app/core/config/app_flavor.dart';
import 'package:centers_app/features/admin/admin_router.dart';

/// Entrypoint of the admin flavor (distributed privately, never on stores).
Future<void> main() =>
    bootstrap(flavor: AppFlavor.admin, routerProvider: adminRouterProvider);
