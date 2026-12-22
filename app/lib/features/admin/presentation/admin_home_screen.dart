import 'package:centers_app/core/widgets/async_result_view.dart';
import 'package:centers_app/features/admin/admin_router.dart';
import 'package:centers_app/features/admin/domain/admin_models.dart';
import 'package:centers_app/features/admin/presentation/admin_providers.dart';
import 'package:centers_app/features/auth/presentation/auth_providers.dart';
import 'package:centers_app/features/auth/presentation/widgets/account_menu.dart';
import 'package:centers_app/features/auth/presentation/widgets/auth_form.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

/// Admin-only home. Must be imported only from the admin entrypoint and
/// other files under `features/admin/` (ADR-0004).
class AdminHomeScreen extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.adminWelcomeTitle),
        actions: const [AccountMenu()],
      ),
      body: RefreshIndicator(
        onRefresh: () => ref.refresh(dashboardProvider.future),
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            AsyncResultView(
              value: ref.watch(dashboardProvider),
              onRetry: () => ref.invalidate(dashboardProvider),
              builder: (context, stats) => _Stats(stats),
            ),
            const SizedBox(height: 16),
            for (final (icon, label, route) in [
              (Icons.store_outlined, l10n.adminCenters, AdminRoutes.centers),
              (Icons.school_outlined, l10n.adminTeachers, AdminRoutes.teachers),
              (Icons.sell_outlined, l10n.adminPlans, AdminRoutes.plans),
              (Icons.history, l10n.adminAudit, AdminRoutes.audit),
            ])
              Card(
                child: ListTile(
                  leading: Icon(icon),
                  title: Text(label),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () async {
                    await context.push(route);
                    ref.invalidate(dashboardProvider);
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _Stats extends StatelessWidget {
  const new(this.stats);

  final DashboardStats stats;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final cells = [
      (l10n.statActiveCenters, stats.activeCenters),
      (l10n.statSuspendedCenters, stats.suspendedCenters),
      (l10n.statStudents, stats.students),
      (l10n.statTeachers, stats.teachers),
      (l10n.statActiveSubscriptions, stats.activeSubscriptions),
      (l10n.statNewStudents, stats.newStudents),
      (l10n.statNewStudentsLastMonth, stats.newStudentsLastMonth),
    ];
    return LayoutBuilder(
      builder: (context, box) => Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final (label, value) in cells)
            SizedBox(
              width: (box.maxWidth - 8) / 2,
              child: Card(
                margin: EdgeInsets.zero,
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('$value', style: theme.textTheme.headlineSmall),
                      Text(label),
                    ],
                  ),
                ),
              ),
            ),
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
