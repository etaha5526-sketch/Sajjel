import 'package:centers_app/features/admin/presentation/admin_home_screen.dart';
import 'package:centers_app/features/admin/presentation/admin_mfa_screen.dart';
import 'package:centers_app/features/admin/presentation/audit_screen.dart';
import 'package:centers_app/features/admin/presentation/billing_screens.dart';
import 'package:centers_app/features/admin/presentation/center_screen.dart';
import 'package:centers_app/features/admin/presentation/centers_screen.dart';
import 'package:centers_app/features/admin/presentation/deletions_screen.dart';
import 'package:centers_app/features/admin/presentation/plans_screens.dart';
import 'package:centers_app/features/admin/presentation/problems_screen.dart';
import 'package:centers_app/features/admin/presentation/students_screens.dart';
import 'package:centers_app/features/admin/presentation/teachers_screen.dart';
import 'package:centers_app/features/admin/presentation/whatsapp_screen.dart';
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
  static const centers = '/centers';
  static const newCenter = '/centers/new';
  static const teachers = '/teachers';
  static const plans = '/plans';
  static const audit = '/audit';
  static const problems = '/problems';
  static const deletions = '/deletions';
  static const whatsapp = '/whatsapp';

  static const billing = '/billing';
  static const usage = '$billing/usage';
  static const invoices = '$billing/invoices';

  static String invoice(String id) => '$invoices/$id';
  static String centerInvoices(String centerId) =>
      '/centers/$centerId/invoices';
  static String center(String id) => '/centers/$id';
  static String students(String centerId) => '/centers/$centerId/students';
  static String centerAudit(String centerId) => '/centers/$centerId/audit';
  static String student(String id) => '/students/$id';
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
        path: AdminRoutes.whatsapp,
        builder: (context, state) => const WhatsappScreen(),
      ),
      GoRoute(
        path: AdminRoutes.billing,
        builder: (context, state) => const AdminBillingScreen(),
      ),
      GoRoute(
        path: AdminRoutes.usage,
        builder: (context, state) => const UsageScreen(),
      ),
      GoRoute(
        path: AdminRoutes.invoices,
        builder: (context, state) => const AdminInvoicesScreen(),
      ),
      GoRoute(
        path: AdminRoutes.invoice(':id'),
        builder: (context, state) =>
            AdminInvoiceScreen(id: state.pathParameters['id']!),
      ),
      GoRoute(
        path: AdminRoutes.centerInvoices(':id'),
        builder: (context, state) =>
            AdminInvoicesScreen(centerId: state.pathParameters['id']),
      ),
      GoRoute(
        path: AdminRoutes.problems,
        builder: (context, state) => const ProblemsScreen(),
      ),
      GoRoute(
        path: AdminRoutes.deletions,
        builder: (_, _) => const DeletionsScreen(),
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
      GoRoute(
        path: AdminRoutes.centers,
        builder: (context, state) => const CentersScreen(),
      ),
      GoRoute(
        path: AdminRoutes.newCenter, // before /centers/:id
        builder: (context, state) => const CreateCenterScreen(),
      ),
      GoRoute(
        path: AdminRoutes.center(':id'),
        builder: (context, state) =>
            CenterScreen(centerId: state.pathParameters['id']!),
      ),
      GoRoute(
        path: AdminRoutes.students(':id'),
        builder: (context, state) =>
            AdminStudentsScreen(centerId: state.pathParameters['id']!),
      ),
      GoRoute(
        path: AdminRoutes.centerAudit(':id'),
        builder: (context, state) =>
            AuditScreen(centerId: state.pathParameters['id']),
      ),
      GoRoute(
        path: AdminRoutes.student(':id'),
        builder: (context, state) =>
            AdminStudentScreen(studentId: state.pathParameters['id']!),
      ),
      GoRoute(
        path: AdminRoutes.teachers,
        builder: (context, state) => const AdminTeachersScreen(),
      ),
      GoRoute(
        path: AdminRoutes.plans,
        builder: (context, state) => const PlansScreen(),
      ),
      GoRoute(
        path: AdminRoutes.audit,
        builder: (context, state) => const AuditScreen(),
      ),
    ],
  );
  ref.onDispose(router.dispose);
  return router;
});
