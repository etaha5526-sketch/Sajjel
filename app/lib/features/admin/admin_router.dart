import 'package:centers_app/features/admin/presentation/admin_home_screen.dart';
import 'package:go_router/go_router.dart';

/// Routes of the admin flavor only.
GoRouter buildAdminRouter() => GoRouter(
  routes: [
    GoRoute(path: '/', builder: (context, state) => const AdminHomeScreen()),
  ],
);
