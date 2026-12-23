import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/core/theme/app_accents.dart';
import 'package:centers_app/core/widgets/actions.dart';
import 'package:centers_app/core/widgets/app_shell.dart';
import 'package:centers_app/core/widgets/async_result_view.dart';
import 'package:centers_app/core/widgets/hub.dart';
import 'package:centers_app/core/widgets/motion.dart';
import 'package:centers_app/features/accounting/presentation/accounting_providers.dart';
import 'package:centers_app/features/attendance/presentation/offline_bar.dart';
import 'package:centers_app/features/attendance/presentation/sessions_screen.dart';
import 'package:centers_app/features/auth/presentation/widgets/account_menu.dart';
import 'package:centers_app/features/billing/presentation/billing_providers.dart';
import 'package:centers_app/features/billing/presentation/billing_screens.dart';
import 'package:centers_app/features/cashbox/presentation/cash_providers.dart';
import 'package:centers_app/features/centers/domain/center_models.dart';
import 'package:centers_app/features/centers/presentation/center_providers.dart';
import 'package:centers_app/features/dashboards/presentation/center_overview.dart';
import 'package:centers_app/features/dashboards/presentation/dashboard_providers.dart';
import 'package:centers_app/features/exams/presentation/exam_providers.dart';
import 'package:centers_app/features/guardians/presentation/message_providers.dart';
import 'package:centers_app/features/home/presentation/home_page.dart';
import 'package:centers_app/features/payments/presentation/payment_providers.dart';
import 'package:centers_app/features/students/presentation/student_providers.dart';
import 'package:centers_app/features/students/presentation/students_screen.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

/// Hides what the user may not open. The server refuses it anyway.
extension _Sections on CenterAccess {
  bool _any(Set<StaffPermission> wanted) => wanted.any(can);

  bool get dashboard => _any(const {
    StaffPermission.reportsView,
    StaffPermission.accountingView,
    StaffPermission.cashboxManage,
  });
  bool get attendance => _any(const {
    StaffPermission.attendanceRecord,
    StaffPermission.attendanceEdit,
    StaffPermission.reportsView,
  });
  bool get students =>
      _any(const {StaffPermission.studentsRead, StaffPermission.studentsWrite});
  bool get exams =>
      _any(const {StaffPermission.examsManage, StaffPermission.reportsView});
  bool get dues => _any(const {
    StaffPermission.paymentsCollect,
    StaffPermission.accountingView,
  });
  bool get receipts => _any(const {
    StaffPermission.paymentsCollect,
    StaffPermission.paymentsVoid,
    StaffPermission.receiptsPrint,
    StaffPermission.accountingView,
  });
}

CenterAccess? _access(WidgetRef ref) =>
    switch (ref.watch(centerAccessProvider).value) {
      Ok(:final value) => value,
      _ => null,
    };

/// The main pages this owner or staff member may open.
List<AppTab> centerTabs(AppLocalizations l10n, WidgetRef ref, AppTab home) {
  final access = _access(ref);
  final centerId = ref.watch(centerIdProvider);
  if (access == null) return [home];
  return [
    home,
    if (centerId != null && access.attendance)
      (
        id: 'attendance',
        icon: Icons.fact_check_outlined,
        selected: Icons.fact_check_rounded,
        label: l10n.attendanceSection,
        page: SessionsScreen(centerId: centerId),
      ),
    if (access.students)
      (
        id: 'students',
        icon: Icons.groups_outlined,
        selected: Icons.groups_rounded,
        label: l10n.studentsTitle,
        page: const StudentsScreen(),
      ),
    if (access.receipts || access.can(StaffPermission.cashboxManage))
      (
        id: 'money',
        icon: Icons.account_balance_wallet_outlined,
        selected: Icons.account_balance_wallet_rounded,
        label: l10n.navMoney,
        page: const CenterMoneyPage(),
      ),
    (
      id: 'more',
      icon: Icons.grid_view_outlined,
      selected: Icons.grid_view_rounded,
      label: l10n.navMore,
      page: const CenterMorePage(),
    ),
  ];
}

HubItem _item(
  BuildContext context,
  IconData icon,
  AppAccent accent,
  String label,
  String route,
) =>
    (icon: icon, accent: accent, label: label, open: () => context.push(route));

List<HubItem> _money(
  BuildContext context,
  AppLocalizations l10n,
  CenterAccess access,
) => [
  if (access.dues) ...[
    _item(
      context,
      Icons.payments_rounded,
      AppAccent.gold,
      l10n.duesTitle,
      PaymentRoutes.dues,
    ),
    _item(
      context,
      Icons.autorenew_rounded,
      AppAccent.coral,
      l10n.renewalsTitle,
      PaymentRoutes.renewals,
    ),
  ],
  if (access.can(StaffPermission.cashboxManage))
    _item(
      context,
      Icons.point_of_sale_rounded,
      AppAccent.green,
      l10n.cashboxTitle,
      CashRoutes.box,
    ),
  if (access.receipts)
    _item(
      context,
      Icons.receipt_long_rounded,
      AppAccent.blue,
      l10n.receiptsTitle,
      PaymentRoutes.receipts,
    ),
  if (access.can(StaffPermission.accountingView))
    _item(
      context,
      Icons.calculate_rounded,
      AppAccent.violet,
      l10n.accountsTitle,
      AccountingRoutes.center,
    ),
];

/// The owner's and staff's start: the center today, at a glance.
class CenterHome extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final value = ref.watch(centerAccessProvider);
    final access = _access(ref);
    final centerId = ref.watch(centerIdProvider);
    final shortcuts = access == null
        ? const <HubItem>[]
        : [
            if (access.students)
              _item(
                context,
                Icons.qr_code_scanner_rounded,
                AppAccent.green,
                l10n.scanCard,
                StudentRoutes.scan,
              ),
            ..._money(context, l10n, access).take(2),
            if (access.can(StaffPermission.guardiansManage))
              _item(
                context,
                Icons.forum_rounded,
                AppAccent.blue,
                l10n.guardianMessages,
                MessageRoutes.home,
              ),
            if (centerId != null && access.exams)
              _item(
                context,
                Icons.quiz_rounded,
                AppAccent.violet,
                l10n.examsSection,
                ExamRoutes.center(centerId),
              ),
          ].take(4).toList();
    return HomePage(
      title: isOwner(ref) ? l10n.roleCenterOwner : l10n.roleCenterStaff,
      onRefresh: () => ref
        ..invalidate(centerAccessProvider)
        ..invalidate(billingDueProvider)
        ..invalidate(centerDashboardProvider),
      lines: [?access?.settings.name],
      header: access == null
          ? null
          : (_) => CodeChip(
              label: l10n.centerCodeLabel,
              code: access.settings.code,
              tooltip: l10n.copyCode,
              onCopy: () => copyText(context, access.settings.code),
            ),
      children: [
        const OfflineBar(),
        if (access == null)
          AsyncResultView(
            value: value,
            onRetry: () => ref.invalidate(centerAccessProvider),
            builder: (_, _) => const SizedBox.shrink(),
          )
        else ...[
          if (access.isOwner)
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: BillingNote(),
            ),
          if (shortcuts.isNotEmpty) ...[
            SectionTitle(l10n.quickActions),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Entrance(child: ShortcutRow(shortcuts)),
            ),
          ],
          if (access.dashboard) const CenterOverview(),
        ],
      ],
    );
  }
}

/// Everything about money, in one place.
class CenterMoneyPage extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final access = _access(ref);
    return Scaffold(
      appBar: AppBar(title: Text(l10n.navMoney)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [if (access != null) HubGrid(_money(context, l10n, access))],
      ),
    );
  }
}

/// The rest, in groups that open and close.
class CenterMorePage extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final access = _access(ref);
    final centerId = ref.watch(centerIdProvider);
    HubItem item(IconData icon, AppAccent accent, String label, String route) =>
        _item(context, icon, accent, label, route);
    return Scaffold(
      appBar: AppBar(title: Text(l10n.navMore), actions: const [AccountMenu()]),
      body: ListView(
        padding: const EdgeInsets.symmetric(vertical: 10),
        children: [
          if (access != null)
            for (final (i, group) in [
              HubGroup(
                icon: Icons.menu_book_rounded,
                accent: AppAccent.blue,
                title: l10n.groupStudy,
                open: true,
                items: [
                  item(
                    Icons.menu_book_outlined,
                    AppAccent.blue,
                    l10n.subjectsTitle,
                    CenterRoutes.subjects,
                  ),
                  item(
                    Icons.inventory_2_outlined,
                    AppAccent.blue,
                    l10n.packagesTitle,
                    CenterRoutes.packages,
                  ),
                  if (centerId != null && access.exams)
                    item(
                      Icons.quiz_outlined,
                      AppAccent.blue,
                      l10n.examsSection,
                      ExamRoutes.center(centerId),
                    ),
                ],
              ),
              HubGroup(
                icon: Icons.groups_rounded,
                accent: AppAccent.violet,
                title: l10n.groupPeople,
                items: [
                  if (access.can(StaffPermission.teachersInvite))
                    item(
                      Icons.school_outlined,
                      AppAccent.violet,
                      l10n.adminTeachers,
                      CenterRoutes.teachers,
                    ),
                  if (access.isOwner)
                    item(
                      Icons.badge_outlined,
                      AppAccent.violet,
                      l10n.staffTitle,
                      CenterRoutes.staff,
                    ),
                  if (access.can(StaffPermission.guardiansManage))
                    item(
                      Icons.forum_outlined,
                      AppAccent.violet,
                      l10n.guardianMessages,
                      MessageRoutes.home,
                    ),
                ],
              ),
              HubGroup(
                icon: Icons.storefront_rounded,
                accent: AppAccent.green,
                title: l10n.groupCenter,
                items: [
                  if (access.dashboard)
                    item(
                      Icons.space_dashboard_outlined,
                      AppAccent.green,
                      l10n.dashboardTitle,
                      DashboardRoutes.center,
                    ),
                  if (access.isOwner) ...[
                    item(
                      Icons.request_quote_outlined,
                      AppAccent.green,
                      l10n.billingTitle,
                      BillingRoutes.home,
                    ),
                    item(
                      Icons.settings_outlined,
                      AppAccent.green,
                      l10n.settingsTitle,
                      CenterRoutes.settings,
                    ),
                    item(
                      Icons.download_outlined,
                      AppAccent.green,
                      l10n.exportCenter,
                      CenterRoutes.export,
                    ),
                  ],
                ],
              ),
            ].indexed)
              if (group.items.isNotEmpty) Entrance(index: i, child: group),
        ],
      ),
    );
  }
}
