import 'package:centers_app/core/widgets/actions.dart';
import 'package:centers_app/core/widgets/async_result_view.dart';
import 'package:centers_app/features/accounting/presentation/accounting_providers.dart';
import 'package:centers_app/features/attendance/presentation/attendance_providers.dart';
import 'package:centers_app/features/attendance/presentation/offline_bar.dart';
import 'package:centers_app/features/billing/presentation/billing_providers.dart';
import 'package:centers_app/features/billing/presentation/billing_screens.dart';
import 'package:centers_app/features/cashbox/presentation/cash_providers.dart';
import 'package:centers_app/features/centers/domain/center_models.dart';
import 'package:centers_app/features/centers/presentation/center_providers.dart';
import 'package:centers_app/features/dashboards/presentation/dashboard_providers.dart';
import 'package:centers_app/features/exams/presentation/exam_providers.dart';
import 'package:centers_app/features/guardians/presentation/message_providers.dart';
import 'package:centers_app/features/payments/presentation/payment_providers.dart';
import 'package:centers_app/features/students/presentation/student_providers.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

/// The owner's and staff's start: the center and the sections they may open.
class CenterHome extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    return AsyncResultView(
      value: ref.watch(centerAccessProvider),
      onRetry: () => ref.invalidate(centerAccessProvider),
      builder: (context, access) {
        final centerId = ref.watch(centerIdProvider);
        final sections = [
          if (access.can(StaffPermission.reportsView) ||
              access.can(StaffPermission.accountingView) ||
              access.can(StaffPermission.cashboxManage))
            (Icons.dashboard, l10n.dashboardTitle, DashboardRoutes.center),
          if (centerId != null &&
              (access.can(StaffPermission.attendanceRecord) ||
                  access.can(StaffPermission.attendanceEdit) ||
                  access.can(StaffPermission.reportsView)))
            (
              Icons.how_to_reg,
              l10n.attendanceSection,
              AttendanceRoutes.day(centerId),
            ),
          if (access.can(StaffPermission.studentsRead) ||
              access.can(StaffPermission.studentsWrite)) ...[
            (Icons.groups, l10n.studentsTitle, StudentRoutes.list),
            (Icons.qr_code_scanner, l10n.scanCard, StudentRoutes.scan),
          ],
          if (centerId != null &&
              (access.can(StaffPermission.examsManage) ||
                  access.can(StaffPermission.reportsView)))
            (Icons.quiz, l10n.examsSection, ExamRoutes.center(centerId)),
          if (access.can(StaffPermission.paymentsCollect) ||
              access.can(StaffPermission.accountingView)) ...[
            (Icons.payments, l10n.duesTitle, PaymentRoutes.dues),
            (Icons.autorenew, l10n.renewalsTitle, PaymentRoutes.renewals),
          ],
          if (access.can(StaffPermission.paymentsCollect) ||
              access.can(StaffPermission.paymentsVoid) ||
              access.can(StaffPermission.receiptsPrint) ||
              access.can(StaffPermission.accountingView))
            (Icons.receipt_long, l10n.receiptsTitle, PaymentRoutes.receipts),
          if (access.can(StaffPermission.accountingView))
            (Icons.calculate, l10n.accountsTitle, AccountingRoutes.center),
          if (access.can(StaffPermission.cashboxManage))
            (Icons.point_of_sale, l10n.cashboxTitle, CashRoutes.box),
          if (access.can(StaffPermission.guardiansManage))
            (Icons.forum, l10n.guardianMessages, MessageRoutes.home),
          (Icons.menu_book, l10n.subjectsTitle, CenterRoutes.subjects),
          (Icons.inventory_2, l10n.packagesTitle, CenterRoutes.packages),
          if (access.can(StaffPermission.teachersInvite))
            (Icons.school, l10n.adminTeachers, CenterRoutes.teachers),
          if (access.isOwner) ...[
            (Icons.badge, l10n.staffTitle, CenterRoutes.staff),
            (Icons.request_quote, l10n.billingTitle, BillingRoutes.home),
            (Icons.settings, l10n.settingsTitle, CenterRoutes.settings),
          ],
        ];
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const OfflineBar(),
            Text(
              access.settings.name,
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            const SizedBox(height: 8),
            InfoTile(l10n.centerCodeLabel, access.settings.code, ltr: true),
            if (access.isOwner) const BillingNote(),
            for (final (icon, title, route) in sections)
              Card(
                child: ListTile(
                  leading: Icon(icon),
                  title: Text(title),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => context.push(route),
                ),
              ),
          ],
        );
      },
    );
  }
}
