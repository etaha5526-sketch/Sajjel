import 'package:centers_app/core/money/money.dart';
import 'package:centers_app/core/security/platform_security.dart';
import 'package:centers_app/core/widgets/actions.dart';
import 'package:centers_app/core/widgets/data_page.dart';
import 'package:centers_app/core/widgets/stat_grid.dart';
import 'package:centers_app/features/accounting/presentation/accounting_providers.dart';
import 'package:centers_app/features/attendance/domain/attendance_models.dart';
import 'package:centers_app/features/attendance/presentation/attendance_widgets.dart';
import 'package:centers_app/features/dashboards/domain/dashboard_models.dart';
import 'package:centers_app/features/dashboards/presentation/center_overview.dart';
import 'package:centers_app/features/dashboards/presentation/dashboard_providers.dart';
import 'package:centers_app/features/dashboards/presentation/pair_chart.dart';
import 'package:centers_app/features/exams/presentation/exam_providers.dart';
import 'package:centers_app/features/payments/presentation/payment_providers.dart';
import 'package:centers_app/features/teachers/presentation/teacher_providers.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

/// The whole center at a glance. Every part shows only to those who may see
/// it; the server leaves the others out.
class CenterDashboardScreen extends ConsumerStatefulWidget {
  const new({super.key});

  @override
  ConsumerState<CenterDashboardScreen> createState() => _DashboardState();
}

class _DashboardState extends ConsumerState<CenterDashboardScreen> {
  Period _period = (month: Month.of(centerToday()), range: null);

  Widget _grid(List<(String, String)> cells) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
    child: StatGrid(cells),
  );

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final provider = centerDashboardProvider((_period.from, _period.to));
    return SecureScreen(
      child: DataPage<CenterDashboard>(
        title: l10n.dashboardTitle,
        value: ref.watch(provider),
        onRefresh: () => ref.invalidate(provider),
        header: PeriodBar(
          period: _period,
          onChanged: (p) => setState(() => _period = p),
        ),
        builder: (context, d) => [
          SavedNote(d.saved),
          ...dashboardNotices(context, ref, d),
          if (d.now case final now?)
            _grid([
              (l10n.statStudents, '${now.students}'),
              (l10n.statActiveSubscriptions, '${now.subscriptions}'),
              (l10n.statTeachers, '${now.teachers}'),
              (l10n.subjectsTitle, '${now.subjects}'),
            ]),
          if (d.fresh case final f?) ...[
            SectionTitle(l10n.newInPeriod),
            InfoTile(l10n.newStudents, '${f.students}'),
            InfoTile(l10n.newSubscriptions, '${f.subscriptions}'),
          ],
          if (d.attendance case final a?) ...[
            SectionTitle(l10n.attendanceSection),
            if (a.present + a.absent == 0)
              ListTile(title: Text(l10n.noAttendanceYet))
            else ...[
              _grid([
                (
                  l10n.attendanceRateLabel,
                  gradePercent(attendanceRate(a.present, a.absent)!),
                ),
                (l10n.sessionsLabel, '${a.sessions}'),
                (l10n.presentLabel, '${a.present}'),
                (l10n.absentLabel, '${a.absent}'),
              ]),
              PairChart(
                days: a.days,
                byMonth: d.byMonth,
                first: l10n.presentLabel,
                second: l10n.absentLabel,
                amount: (n) => '$n',
              ),
              if (a.subjects.isNotEmpty) ...[
                SectionTitle(l10n.mostAbsence),
                for (final s in a.subjects)
                  InfoTile(
                    s.name,
                    l10n.absenceLine(
                      gradePercent(100 - attendanceRate(s.present, s.absent)!),
                      s.absent,
                    ),
                  ),
              ],
            ],
          ],
          if (d.money case final m?) ...[
            SectionTitle(l10n.moneySection),
            InfoTile(l10n.incomeLabel, l10n.money(m.income)),
            InfoTile(l10n.cashExpenses, l10n.money(m.expenses)),
            InfoTile(l10n.cashPayouts, l10n.money(m.payouts)),
            () {
              final net = m.income - m.expenses - m.payouts;
              return net.isNegative
                  ? InfoTile(l10n.cashLoss, l10n.money(-net))
                  : InfoTile(l10n.cashNet, l10n.money(net));
            }(),
            PairChart(
              days: m.days,
              byMonth: d.byMonth,
              first: l10n.incomeLabel,
              second: l10n.spentLabel,
              amount: (n) => l10n.money(Money.fromPiasters(n)),
            ),
          ],
          if (d.dues case final u?) ...[
            SectionTitle(l10n.teacherDuesNow),
            ListTile(
              title: Text(l10n.money(u.owed)),
              subtitle: Text(
                [
                  l10n.teachersOwed(u.teachers),
                  if (u.waiting > 0) l10n.teachersWaiting(u.waiting),
                ].join('\n'),
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => context.push(AccountingRoutes.center),
            ),
          ],
        ],
      ),
    );
  }
}
