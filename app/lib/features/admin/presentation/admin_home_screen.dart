import 'package:centers_app/core/theme/app_accents.dart';
import 'package:centers_app/core/widgets/actions.dart';
import 'package:centers_app/core/widgets/app_shell.dart';
import 'package:centers_app/core/widgets/async_result_view.dart';
import 'package:centers_app/core/widgets/hub.dart';
import 'package:centers_app/core/widgets/motion.dart';
import 'package:centers_app/core/widgets/stat_tiles.dart';
import 'package:centers_app/features/admin/admin_router.dart';
import 'package:centers_app/features/admin/domain/admin_models.dart';
import 'package:centers_app/features/admin/presentation/admin_providers.dart';
import 'package:centers_app/features/admin/presentation/billing_screens.dart';
import 'package:centers_app/features/admin/presentation/centers_screen.dart';
import 'package:centers_app/features/auth/presentation/auth_providers.dart';
import 'package:centers_app/features/auth/presentation/widgets/account_menu.dart';
import 'package:centers_app/features/auth/presentation/widgets/auth_form.dart';
import 'package:centers_app/features/home/presentation/home_page.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

/// The main pages of the platform owner, behind a bottom bar.
class AdminHomeScreen extends StatelessWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return AppShell(
      tabs: [
        (
          id: 'home',
          icon: Icons.home_outlined,
          selected: Icons.home_rounded,
          label: l10n.navHome,
          page: const _Home(),
        ),
        (
          id: 'centers',
          icon: Icons.storefront_outlined,
          selected: Icons.storefront_rounded,
          label: l10n.adminCenters,
          page: const CentersScreen(),
        ),
        (
          id: 'billing',
          icon: Icons.receipt_long_outlined,
          selected: Icons.receipt_long_rounded,
          label: l10n.invoicesTitle,
          page: const AdminBillingScreen(),
        ),
        (
          id: 'more',
          icon: Icons.grid_view_outlined,
          selected: Icons.grid_view_rounded,
          label: l10n.navMore,
          page: const _More(),
        ),
      ],
    );
  }
}

class _Home extends ConsumerWidget {
  const new();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    return HomePage(
      title: l10n.adminWelcomeTitle,
      onRefresh: () => ref.invalidate(dashboardProvider),
      children: [
        SectionTitle(l10n.quickActions),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: Entrance(
            child: ShortcutRow([
              (
                icon: Icons.add_business_rounded,
                accent: AppAccent.green,
                label: l10n.createCenter,
                open: () async {
                  final id = await context.push<String>(AdminRoutes.newCenter);
                  if (id == null || !context.mounted) return;
                  await context.push(AdminRoutes.center(id));
                  ref.invalidate(dashboardProvider);
                },
              ),
              (
                icon: Icons.stacked_bar_chart_rounded,
                accent: AppAccent.gold,
                label: l10n.centersUsage,
                open: () => context.push(AdminRoutes.usage),
              ),
              (
                icon: Icons.sell_rounded,
                accent: AppAccent.violet,
                label: l10n.adminPlans,
                open: () => context.push(AdminRoutes.plans),
              ),
            ]),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          child: AsyncResultView(
            value: ref.watch(dashboardProvider),
            onRetry: () => ref.invalidate(dashboardProvider),
            builder: (context, stats) => _Stats(stats),
          ),
        ),
      ],
    );
  }
}

class _Stats extends StatelessWidget {
  const new(this.stats);

  final DashboardStats stats;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return StatTiles([
      for (final (icon, accent, label, value) in [
        (
          Icons.storefront_rounded,
          AppAccent.green,
          l10n.statActiveCenters,
          stats.activeCenters,
        ),
        (
          Icons.block_rounded,
          AppAccent.coral,
          l10n.statSuspendedCenters,
          stats.suspendedCenters,
        ),
        (
          Icons.groups_rounded,
          AppAccent.violet,
          l10n.statStudents,
          stats.students,
        ),
        (
          Icons.school_rounded,
          AppAccent.blue,
          l10n.statTeachers,
          stats.teachers,
        ),
        (
          Icons.verified_rounded,
          AppAccent.gold,
          l10n.statActiveSubscriptions,
          stats.activeSubscriptions,
        ),
        (
          Icons.person_add_rounded,
          AppAccent.green,
          l10n.statNewStudents,
          stats.newStudents,
        ),
        (
          Icons.history_rounded,
          AppAccent.violet,
          l10n.statNewStudentsLastMonth,
          stats.newStudentsLastMonth,
        ),
      ])
        (icon: icon, accent: accent, label: label, value: value, text: null),
    ]);
  }
}

class _More extends StatelessWidget {
  const new();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    HubItem item(IconData icon, AppAccent accent, String label, String route) =>
        (
          icon: icon,
          accent: accent,
          label: label,
          open: () => context.push(route),
        );
    return Scaffold(
      appBar: AppBar(title: Text(l10n.navMore), actions: const [AccountMenu()]),
      body: ListView(
        padding: const EdgeInsets.symmetric(vertical: 10),
        children: [
          for (final (i, group) in [
            HubGroup(
              icon: Icons.storefront_rounded,
              accent: AppAccent.green,
              title: l10n.adminCenters,
              open: true,
              items: [
                item(
                  Icons.school_outlined,
                  AppAccent.green,
                  l10n.adminTeachers,
                  AdminRoutes.teachers,
                ),
                item(
                  Icons.sell_outlined,
                  AppAccent.green,
                  l10n.adminPlans,
                  AdminRoutes.plans,
                ),
                item(
                  Icons.forum_outlined,
                  AppAccent.green,
                  l10n.adminWhatsapp,
                  AdminRoutes.whatsapp,
                ),
              ],
            ),
            HubGroup(
              icon: Icons.shield_rounded,
              accent: AppAccent.blue,
              title: l10n.groupFollow,
              items: [
                item(
                  Icons.history,
                  AppAccent.blue,
                  l10n.adminAudit,
                  AdminRoutes.audit,
                ),
                item(
                  Icons.fact_check_outlined,
                  AppAccent.blue,
                  l10n.jobProblems,
                  AdminRoutes.problems,
                ),
                item(
                  Icons.person_remove_outlined,
                  AppAccent.blue,
                  l10n.deletionRequests,
                  AdminRoutes.deletions,
                ),
              ],
            ),
          ].indexed)
            Entrance(index: i, child: group),
        ],
      ),
    );
  }
}

/// Shown when a non-admin account signs in to the admin app.
class NotAdminScreen extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    return AuthPage(
      title: l10n.adminWelcomeTitle,
      children: [
        Text(l10n.notAnAdminAccount, textAlign: TextAlign.center),
        const SizedBox(height: 24),
        FilledButton(
          onPressed: () => ref.read(authRepositoryProvider).signOut(),
          child: Text(l10n.signOut),
        ),
      ],
    );
  }
}
