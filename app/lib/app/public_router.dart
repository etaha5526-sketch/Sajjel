import 'package:centers_app/features/auth/presentation/auth_providers.dart';
import 'package:centers_app/features/auth/presentation/auth_routes.dart';
import 'package:centers_app/features/auth/presentation/screens/change_password_screen.dart';
import 'package:centers_app/features/auth/presentation/screens/student_activate_screen.dart';
import 'package:centers_app/features/auth/presentation/screens/student_login_screen.dart';
import 'package:centers_app/features/auth/presentation/screens/teacher_signup_screen.dart';
import 'package:centers_app/features/auth/presentation/screens/username_login_screen.dart';
import 'package:centers_app/features/catalog/presentation/packages_screen.dart';
import 'package:centers_app/features/catalog/presentation/subject_screen.dart';
import 'package:centers_app/features/catalog/presentation/subjects_screen.dart';
import 'package:centers_app/features/centers/presentation/center_providers.dart';
import 'package:centers_app/features/centers/presentation/center_settings_screen.dart';
import 'package:centers_app/features/centers/presentation/staff_screen.dart';
import 'package:centers_app/features/home/presentation/home_screen.dart';
import 'package:centers_app/features/home/presentation/welcome_screen.dart';
import 'package:centers_app/features/teachers/presentation/center_teachers_screen.dart';
import 'package:centers_app/features/teachers/presentation/teacher_center_screen.dart';
import 'package:centers_app/features/teachers/presentation/teacher_providers.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

/// Router of the public flavor (students, teachers, centers). Admin routes do
/// not exist here (ADR-0004).
final publicRouterProvider = Provider<GoRouter>((ref) {
  final auth = authRefreshListenable(ref);
  final router = GoRouter(
    initialLocation: AuthRoutes.welcome,
    refreshListenable: auth,
    redirect: (context, state) =>
        publicRedirect(auth.value, state.matchedLocation),
    routes: [
      GoRoute(path: '/', redirect: (_, _) => AuthRoutes.home),
      GoRoute(
        path: AuthRoutes.welcome,
        builder: (context, state) => const WelcomeScreen(),
      ),
      GoRoute(
        path: AuthRoutes.studentLogin,
        builder: (context, state) => const StudentLoginScreen(),
      ),
      GoRoute(
        path: AuthRoutes.teacherLogin,
        builder: (context, state) {
          final l10n = AppLocalizations.of(context);
          return UsernameLoginScreen(
            title: l10n.teacherLoginTitle,
            footer: TextButton(
              onPressed: () => context.push(AuthRoutes.teacherSignup),
              child: Text(l10n.noTeacherAccount),
            ),
          );
        },
      ),
      GoRoute(
        path: AuthRoutes.centerLogin,
        builder: (context, state) => UsernameLoginScreen(
          title: AppLocalizations.of(context).centerLoginTitle,
        ),
      ),
      GoRoute(
        path: AuthRoutes.teacherSignup,
        builder: (context, state) => const TeacherSignupScreen(),
      ),
      GoRoute(
        path: AuthRoutes.activate,
        builder: (context, state) => const StudentActivateScreen(),
      ),
      GoRoute(
        path: AuthRoutes.home,
        builder: (context, state) => const HomeScreen(),
      ),
      GoRoute(
        path: AuthRoutes.changePassword,
        builder: (context, state) => const ChangePasswordScreen(),
      ),
      GoRoute(
        path: CenterRoutes.settings,
        builder: (context, state) => const CenterSettingsScreen(),
      ),
      GoRoute(
        path: CenterRoutes.staff,
        builder: (context, state) => const StaffScreen(),
      ),
      GoRoute(
        path: CenterRoutes.subjects,
        builder: (context, state) => const SubjectsScreen(),
      ),
      GoRoute(
        path: CenterRoutes.subject(':id'),
        builder: (context, state) =>
            SubjectScreen(id: state.pathParameters['id']!),
      ),
      GoRoute(
        path: CenterRoutes.packages,
        builder: (context, state) => const PackagesScreen(),
      ),
      GoRoute(
        path: CenterRoutes.teachers,
        builder: (context, state) => const CenterTeachersScreen(),
      ),
      GoRoute(
        path: TeacherRoutes.center(':id'),
        builder: (context, state) =>
            TeacherCenterScreen(id: state.pathParameters['id']!),
      ),
    ],
  );
  ref.onDispose(router.dispose);
  return router;
});
