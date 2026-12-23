import 'package:centers_app/core/security/platform_security.dart';
import 'package:centers_app/core/time/center_time.dart';
import 'package:centers_app/core/widgets/actions.dart';
import 'package:centers_app/core/widgets/async_result_view.dart';
import 'package:centers_app/core/widgets/data_page.dart';
import 'package:centers_app/core/widgets/stat_tiles.dart';
import 'package:centers_app/features/attendance/domain/attendance_models.dart';
import 'package:centers_app/features/attendance/presentation/attendance_providers.dart';
import 'package:centers_app/features/attendance/presentation/attendance_widgets.dart';
import 'package:centers_app/features/dashboards/domain/dashboard_models.dart';
import 'package:centers_app/features/exams/presentation/exam_providers.dart';
import 'package:centers_app/features/teachers/presentation/teacher_providers.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

/// One student month by month; without an [id] the signed-in student.
class StudentMonthScreen extends ConsumerStatefulWidget {
  const new({this.id, super.key});

  final String? id;

  @override
  ConsumerState<StudentMonthScreen> createState() => _StudentMonthState();
}

class _StudentMonthState extends ConsumerState<StudentMonthScreen> {
  Month _month = Month.of(centerToday());

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final time = CenterTime();
    final query = (studentId: widget.id, month: _month);
    return SecureScreen(
      child: DataPage<StudentMonth>(
        title: widget.id == null ? l10n.myAttendance : l10n.studentAttendance,
        value: ref.watch(studentMonthProvider(query)),
        onRefresh: () => ref.invalidate(studentMonthProvider(query)),
        builder: (context, m) => [
          MonthBar(
            month: _month,
            onChanged: (month) => setState(() => _month = month),
          ),
          if (m.rows.isEmpty) EmptyView(message: l10n.reportEmpty),
          for (final s in m.subjects)
            ListTile(
              title: Text(s.name),
              subtitle: Text(countsText(l10n, s.counts)),
              trailing: switch (attendanceRate(
                s.counts.present,
                s.counts.absent,
              )) {
                final rate? => RateRing(
                  percent: rate,
                  label: gradePercent(rate),
                  size: 52,
                ),
                null => null,
              },
            ),
          if (m.rows.isNotEmpty) SectionTitle(l10n.sessionsTitle),
          for (final r in m.rows)
            ListTile(
              leading: StatusIcon(r.status),
              title: Text('${statusText(l10n, r.status)} · ${r.subject}'),
              subtitle: Text(
                '${time.date(r.startsAt, l10n.localeName)} '
                '${time.time(r.startsAt, l10n.localeName)}',
              ),
            ),
        ],
      ),
    );
  }
}
