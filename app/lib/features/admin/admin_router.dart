import 'package:centers_app/features/admin/presentation/admin_home_screen.dart';
import 'package:centers_app/features/admin/presentation/admin_mfa_screen.dart';
import 'package:centers_app/features/auth/domain/app_role.dart';
import 'package:centers_app/features/auth/domain/auth_status.dart';
import 'package:centers_app/features/auth/presentation/auth_providers.dart';
import 'package:centers_app/features/auth/presentation/auth_routes.dart';
import 'package:centers_app/features/auth/presentation/screens/change_password_screen.dart';
import 'package:centers_app/features/auth/presentation/screens/username_login_screen.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

abstract final class AdminRoutes {
  static const login = '/login';
  static const mfa = '/mfa';
  static const notAdmin = '/not-admin';
  static const home = '/';
}

/// Admin flavor routing: only a platform admin with a TOTP-verified (AAL2)
/// session reaches the admin screens (CLAUDE.md §6). The database enforces
/// the same rule; this only keeps the UI honest.
String? adminRedirect(AuthStatus status, String location) {
  final target = switch (status) {
    SignedOut() => AdminRoutes.login,
    SignedIn(role: != AppRole.platformAdmin) => AdminRoutes.notAdmin,
    SignedIn(mustChangePassword: true) => AuthRoutes.changePassword,
    SignedIn(aal2: false) => AdminRoutes.mfa,
    SignedIn() => null,
  };
  if (target == null) {
    const gated = {
      AdminRoutes.login,
      AdminRoutes.mfa,
      AdminRoutes.notAdmin,
      AuthRoutes.changePassword,
    };
    return gated.contains(location) ? AdminRoutes.home : null;
  }
  return location == target ? null : target;
}

final adminRouterProvider = Provider<GoRouter>((ref) {
  final auth = authRefreshListenable(ref);
  final router = GoRouter(
    initialLocation: AdminRoutes.home,
    refreshListenable: auth,
    redirect: (context, state) =>
        adminRedirect(auth.value, state.matchedLocation),
    routes: [
      GoRoute(
        path: AdminRoutes.login,
        builder: (context, state) => UsernameLoginScreen(
          title: AppLocalizations.of(context).adminWelcomeTitle,
        ),
      ),
      GoRoute(
        path: AdminRoutes.mfa,
        builder: (context, state) => const AdminMfaScreen(),
      ),
      GoRoute(
        path: AdminRoutes.notAdmin,
        builder: (context, state) => const NotAdminScreen(),
      ),
      GoRoute(
        path: AuthRoutes.changePassword,
        builder: (context, state) => const ChangePasswordScreen(),
      ),
      GoRoute(
        path: AdminRoutes.home,
        builder: (context, state) => const AdminHomeScreen(),
      ),
    ],
  );
  ref.onDispose(router.dispose);
  return router;
});
