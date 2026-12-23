import 'package:centers_app/core/widgets/app_shell.dart';
import 'package:centers_app/features/accounting/presentation/accounts_screens.dart';
import 'package:centers_app/features/attendance/presentation/student_month_screen.dart';
import 'package:centers_app/features/auth/domain/app_role.dart';
import 'package:centers_app/features/auth/domain/auth_status.dart';
import 'package:centers_app/features/auth/presentation/auth_providers.dart';
import 'package:centers_app/features/centers/presentation/center_home.dart';
import 'package:centers_app/features/exams/presentation/student_progress_screen.dart';
import 'package:centers_app/features/home/presentation/home_page.dart';
import 'package:centers_app/features/payments/presentation/account_screen.dart';
import 'package:centers_app/features/students/presentation/student_home.dart';
import 'package:centers_app/features/teachers/presentation/teacher_home.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

/// The main pages of the signed-in role, behind a bottom bar.
class HomeScreen extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final status = ref.watch(authStatusProvider);
    if (status is! SignedIn) return const SizedBox.shrink();
    AppTab home(Widget page) => (
      id: 'home',
      icon: Icons.home_outlined,
      selected: Icons.home_rounded,
      label: l10n.navHome,
      page: page,
    );
    return switch (status.role) {
      AppRole.centerOwner || AppRole.centerStaff => AppShell(
        tabs: centerTabs(l10n, ref, home(const CenterHome())),
      ),
      AppRole.teacher => AppShell(
        tabs: [
          home(const TeacherHome()),
          (
            id: 'centers',
            icon: Icons.storefront_outlined,
            selected: Icons.storefront_rounded,
            label: l10n.myCenters,
            page: const TeacherCentersPage(),
          ),
          (
            id: 'accounts',
            icon: Icons.account_balance_wallet_outlined,
            selected: Icons.account_balance_wallet_rounded,
            label: l10n.myAccountsTitle,
            page: const MyDuesScreen(),
          ),
        ],
      ),
      AppRole.student => AppShell(
        tabs: [
          home(const StudentHome()),
          (
            id: 'attendance',
            icon: Icons.fact_check_outlined,
            selected: Icons.fact_check_rounded,
            label: l10n.attendanceSection,
            page: const StudentMonthScreen(),
          ),
          (
            id: 'grades',
            icon: Icons.insights_outlined,
            selected: Icons.insights_rounded,
            label: l10n.navGrades,
            page: const StudentProgressScreen(),
          ),
          (
            id: 'account',
            icon: Icons.account_balance_wallet_outlined,
            selected: Icons.account_balance_wallet_rounded,
            label: l10n.navAccount,
            page: const AccountScreen(),
          ),
        ],
      ),
      AppRole.platformAdmin => HomePage(
        title: l10n.rolePlatformAdmin,
        onRefresh: () {},
        children: [
          Padding(
            padding: const EdgeInsets.all(24),
            child: Text(l10n.adminUsesAdminApp),
          ),
        ],
      ),
    };
  }
}
