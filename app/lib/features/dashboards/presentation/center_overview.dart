import 'package:centers_app/core/money/money.dart';
import 'package:centers_app/core/security/platform_security.dart';
import 'package:centers_app/core/theme/app_accents.dart';
import 'package:centers_app/core/theme/app_colors.dart';
import 'package:centers_app/core/widgets/actions.dart';
import 'package:centers_app/core/widgets/async_result_view.dart';
import 'package:centers_app/core/widgets/motion.dart';
import 'package:centers_app/core/widgets/stat_grid.dart';
import 'package:centers_app/core/widgets/stat_tiles.dart';
import 'package:centers_app/features/attendance/domain/attendance_models.dart';
import 'package:centers_app/features/cashbox/presentation/cash_providers.dart';
import 'package:centers_app/features/centers/domain/center_models.dart';
import 'package:centers_app/features/centers/presentation/center_providers.dart';
import 'package:centers_app/features/dashboards/domain/dashboard_models.dart';
import 'package:centers_app/features/dashboards/presentation/dashboard_providers.dart';
import 'package:centers_app/features/dashboards/presentation/pair_chart.dart';
import 'package:centers_app/features/exams/presentation/exam_providers.dart';
import 'package:centers_app/features/payments/presentation/payment_providers.dart';
import 'package:centers_app/features/teachers/presentation/teacher_providers.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

/// What needs a look, on the home page and on the dashboard.
List<Widget> dashboardNotices(
  BuildContext context,
  WidgetRef ref,
  CenterDashboard d,
) {
  final l10n = AppLocalizations.of(context);
  Widget notice(String text, IconData icon, [String? route]) => Card(
    margin: const EdgeInsets.fromLTRB(16, 8, 16, 0),
    color: AppAccent.coral.soft,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.all(Radius.circular(16)),
    ),
    clipBehavior: Clip.antiAlias,
    child: ListTile(
      leading: Icon(icon, color: AppAccent.coral.ink),
      title: Text(text),
      trailing: route == null ? null : const Icon(Icons.chevron_right),
      onTap: route == null ? null : () => context.push(route),
    ),
  );
  return [
    if (d.lockouts > 0)
      notice(l10n.lockoutsNotice(d.lockouts), Icons.lock_clock_rounded),
    if (d.renewals case final n? when n > 0)
      notice(
        n >= 100 ? l10n.renewalsMany : l10n.renewalsNotice(n),
        Icons.autorenew_rounded,
        canDo(ref, StaffPermission.paymentsCollect) ||
                canDo(ref, StaffPermission.accountingView)
            ? PaymentRoutes.renewals
            : null,
      ),
    if (d.money case final m? when !m.difference.isZero)
      notice(
        l10n.drawerNotice(l10n.cashDifference(m.difference)),
        Icons.warning_amber_rounded,
        canDo(ref, StaffPermission.cashboxManage) ? CashRoutes.days : null,
      ),
  ];
}

/// This month on the home page: figures, attendance and money. The dashboard
/// has the rest and other periods.
class CenterOverview extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final month = Month.of(centerToday());
    final provider = centerDashboardProvider((month.first, month.last));
    return SecureScreen(
      child: AsyncResultView(
        value: ref.watch(provider),
        onRetry: () => ref.invalidate(provider),
        builder: (context, d) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: 8),
            SavedNote(d.saved),
            ...dashboardNotices(context, ref, d),
            if (d.now case final now?)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: StatTiles([
                  (
                    icon: Icons.groups_rounded,
                    accent: AppAccent.violet,
                    label: l10n.statStudents,
                    value: now.students,
                    text: null,
                  ),
                  (
                    icon: Icons.verified_rounded,
                    accent: AppAccent.gold,
                    label: l10n.statActiveSubscriptions,
                    value: now.subscriptions,
                    text: null,
                  ),
                  (
                    icon: Icons.school_rounded,
                    accent: AppAccent.blue,
                    label: l10n.statTeachers,
                    value: now.teachers,
                    text: null,
                  ),
                  (
                    icon: Icons.menu_book_rounded,
                    accent: AppAccent.green,
                    label: l10n.subjectsTitle,
                    value: now.subjects,
                    text: null,
                  ),
                ]),
              ),
            if (d.attendance != null || d.money != null)
              SectionTitle(l10n.thisMonth),
            if (d.attendance case final a? when a.present + a.absent > 0)
              _Attendance(a.present, a.absent, a.sessions),
            if (d.money case final m?)
              Entrance(
                index: 3,
                child: Card(
                  margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                  child: Padding(
                    padding: const EdgeInsets.only(top: 16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          child: Text(
                            l10n.moneySection,
                            style: theme.textTheme.titleMedium,
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                          child: Wrap(
                            spacing: 24,
                            runSpacing: 8,
                            children: [
                              _Amount(
                                l10n.incomeLabel,
                                m.income,
                                AppAccent.green.ink,
                              ),
                              _Amount(
                                l10n.spentLabel,
                                m.expenses + m.payouts,
                                AppAccent.gold.ink,
                              ),
                            ],
                          ),
                        ),
                        PairChart(
                          days: m.days,
                          byMonth: d.byMonth,
                          first: l10n.incomeLabel,
                          second: l10n.spentLabel,
                          amount: (n) => l10n.money(Money.fromPiasters(n)),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
              child: OutlinedButton.icon(
                onPressed: () => context.push(DashboardRoutes.center),
                icon: const Icon(Icons.space_dashboard_outlined),
                label: Text(l10n.allDetails),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Attendance extends StatelessWidget {
  const new(this.present, this.absent, this.sessions);

  final int present;
  final int absent;
  final int sessions;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    final rate = attendanceRate(present, absent)!;
    Widget line(IconData icon, Color color, String label, int n) => Row(
      spacing: 8,
      children: [
        Icon(icon, color: color, size: 20),
        Expanded(child: Text(label)),
        Text('$n', style: text.titleMedium),
      ],
    );
    return Entrance(
      index: 2,
      child: Card(
        margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            spacing: 20,
            children: [
              MergeSemantics(
                child: Semantics(
                  label: l10n.attendanceRateLabel,
                  child: RateRing(percent: rate, label: gradePercent(rate)),
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 8,
                  children: [
                    Text(l10n.attendanceRateLabel, style: text.titleMedium),
                    line(
                      Icons.check_circle_rounded,
                      AppColors.success,
                      l10n.presentLabel,
                      present,
                    ),
                    line(
                      Icons.cancel_rounded,
                      AppColors.error,
                      l10n.absentLabel,
                      absent,
                    ),
                    line(
                      Icons.event_rounded,
                      AppColors.info,
                      l10n.sessionsLabel,
                      sessions,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Amount extends StatelessWidget {
  const new(this.label, this.value, this.color);

  final String label;
  final Money value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    return MergeSemantics(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: text.bodySmall),
          CountUp(
            value.piasters,
            text: (v) => l10n.money(Money.fromPiasters(v)),
            style: text.titleLarge?.copyWith(
              color: color,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}
