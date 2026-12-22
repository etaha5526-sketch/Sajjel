import 'package:centers_app/core/export/table_export.dart';
import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/core/security/platform_security.dart';
import 'package:centers_app/core/widgets/async_result_view.dart';
import 'package:centers_app/features/attendance/domain/attendance_models.dart';
import 'package:centers_app/features/attendance/domain/attendance_repository.dart';
import 'package:centers_app/features/attendance/presentation/attendance_providers.dart';
import 'package:centers_app/features/attendance/presentation/attendance_widgets.dart';
import 'package:centers_app/features/students/presentation/students_screen.dart';
import 'package:centers_app/features/teachers/presentation/teacher_providers.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

/// Attendance and absence per student in one month, and the absence list.
class AttendanceReportScreen extends ConsumerStatefulWidget {
  const new({required this.centerId, super.key});

  final String centerId;

  @override
  ConsumerState<AttendanceReportScreen> createState() => _ReportState();
}

class _ReportState extends ConsumerState<AttendanceReportScreen> {
  Month _month = Month.of(centerToday());
  String? _subject;
  bool _absentOnly = false;

  TotalsQuery get _query => (
    centerId: widget.centerId,
    month: _month,
    subjectId: _subject,
    absentOnly: _absentOnly,
  );

  ExportTable _table(List<StudentTotals> rows, String subject) {
    final l10n = AppLocalizations.of(context);
    return (
      title: _absentOnly ? l10n.absenceList : l10n.attendanceReport,
      subtitle: [
        DateFormat.yMMMM(l10n.localeName).format(_month.start),
        subject,
      ].join(' · '),
      headers: [
        l10n.columnNumber,
        l10n.columnName,
        l10n.gradeLabel,
        l10n.attendancePresent,
        l10n.attendanceAbsent,
        l10n.attendanceExcused,
      ],
      rows: [
        for (final r in rows)
          [
            '${r.student.number}',
            r.student.name,
            r.student.grade ?? '',
            '${r.counts.present}',
            '${r.counts.absent}',
            '${r.counts.excused}',
          ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final subjects = attendanceSubjects(ref, widget.centerId);
    final value = ref.watch(totalsProvider(_query));
    final rows = switch (value.value) {
      Ok(:final value) => value,
      _ => const <StudentTotals>[],
    };
    final subject =
        subjects.where((s) => s.id == _subject).firstOrNull?.title ??
        l10n.allSubjects;
    return SecureScreen(
      child: Scaffold(
        appBar: AppBar(
          title: Text(l10n.attendanceReport),
          actions: [
            if (rows.isNotEmpty) ExportMenu(table: () => _table(rows, subject)),
          ],
        ),
        body: SafeArea(
          child: Column(
            children: [
              MonthBar(
                month: _month,
                onChanged: (m) => setState(() => _month = m),
              ),
              if (subjects.length > 1)
                SubjectChips(
                  subjects: [for (final s in subjects) (s.id, s.title)],
                  selected: _subject,
                  onChanged: (id) => setState(() => _subject = id),
                ),
              SwitchListTile(
                title: Text(l10n.absenceList),
                value: _absentOnly,
                onChanged: (on) => setState(() => _absentOnly = on),
              ),
              if (rows.length == AttendanceRepository.totalsLimit)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Text(
                    l10n.reportLimit(AttendanceRepository.totalsLimit),
                  ),
                ),
              Expanded(
                child: rows.isEmpty
                    ? Center(
                        child: AsyncResultView(
                          value: value,
                          onRetry: () => ref.invalidate(totalsProvider),
                          isEmpty: (rows) => rows.isEmpty,
                          empty: EmptyView(message: l10n.reportEmpty),
                          builder: (_, _) => const SizedBox.shrink(),
                        ),
                      )
                    : ListView.builder(
                        itemCount: rows.length,
                        itemBuilder: (context, i) {
                          final r = rows[i];
                          return ListTile(
                            title: Text(r.student.name),
                            subtitle: Text(
                              '${r.student.number} · '
                              '${countsText(l10n, r.counts)}',
                            ),
                            trailing: const Icon(Icons.chevron_right),
                            onTap: () => context.push(
                              AttendanceRoutes.student(r.student.id),
                            ),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
