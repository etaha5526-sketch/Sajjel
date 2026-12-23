import 'package:centers_app/core/money/money.dart';
import 'package:centers_app/core/theme/app_accents.dart';
import 'package:centers_app/core/time/center_time.dart';
import 'package:centers_app/core/widgets/actions.dart';
import 'package:centers_app/core/widgets/async_result_view.dart';
import 'package:centers_app/core/widgets/stat_grid.dart';
import 'package:centers_app/core/widgets/stat_tiles.dart';
import 'package:centers_app/features/attendance/presentation/attendance_providers.dart';
import 'package:centers_app/features/dashboards/domain/dashboard_models.dart';
import 'package:centers_app/features/dashboards/presentation/dashboard_providers.dart';
import 'package:centers_app/features/exams/domain/exam_models.dart';
import 'package:centers_app/features/exams/presentation/exam_providers.dart';
import 'package:centers_app/features/payments/presentation/payment_providers.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

/// The teacher's day over all his centers, on his home page.
class TeacherDashboardView extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final time = CenterTime();
    return AsyncResultView(
      value: ref.watch(teacherDashboardProvider),
      onRetry: () => ref.invalidate(teacherDashboardProvider),
      builder: (context, d) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SavedNote(d.saved),
          StatTiles([
            (
              icon: Icons.groups_rounded,
              accent: AppAccent.violet,
              label: l10n.statStudents,
              value: d.students,
              text: null,
            ),
            (
              icon: Icons.account_balance_wallet_rounded,
              accent: AppAccent.gold,
              label: l10n.myBalanceLabel,
              value: d.balance.piasters,
              text: (v) => l10n.money(Money.fromPiasters(v)),
            ),
          ]),
          SectionTitle(l10n.todaySessions),
          if (d.today.isEmpty) ListTile(title: Text(l10n.noTodaySessions)),
          for (final s in d.today)
            ListTile(
              leading: Icon(s.cancelled ? Icons.event_busy : Icons.schedule),
              title: Text(
                '${time.time(s.startsAt, l10n.localeName)} · ${s.subject}',
              ),
              subtitle: Text(
                [
                  [s.center, ?s.group].join(' · '),
                  if (s.cancelled)
                    l10n.sessionCancelledMark
                  else
                    l10n.presentOf(s.present, s.expected),
                ].join('\n'),
              ),
              trailing: s.cancelled ? null : const Icon(Icons.chevron_right),
              onTap: s.cancelled
                  ? null
                  : () => context.push(AttendanceRoutes.session(s.id)),
            ),
          if (d.subjects.isNotEmpty) ...[
            SectionTitle(l10n.attendance30),
            for (final s in d.subjects)
              ListTile(
                title: Text(s.subject),
                subtitle: Text('${s.center} · ${l10n.studentsN(s.students)}'),
                trailing: switch (attendanceRate(s.present, s.absent)) {
                  final rate? => RateRing(
                    percent: rate,
                    label: gradePercent(rate),
                    size: 52,
                  ),
                  null => const Text('—'),
                },
              ),
          ],
          if (d.exams.isNotEmpty) ...[
            SectionTitle(l10n.lastExams),
            for (final e in d.exams)
              ListTile(
                title: Text(e.title),
                subtitle: Text(
                  [
                    '${e.subject} · ${e.center}',
                    if (e.average case final a?)
                      l10n.examAverageLine(
                        '${scoreText(a)} / ${scoreText(e.max)}',
                      ),
                    if (!e.published) l10n.notPublishedYet,
                  ].join('\n'),
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => context.push(ExamRoutes.exam(e.id)),
              ),
          ],
        ],
      ),
    );
  }
}
