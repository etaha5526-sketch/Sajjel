import 'package:centers_app/core/export/table_export.dart';
import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/core/security/platform_security.dart';
import 'package:centers_app/core/widgets/actions.dart';
import 'package:centers_app/core/widgets/async_result_view.dart';
import 'package:centers_app/features/attendance/domain/attendance_models.dart';
import 'package:centers_app/features/attendance/presentation/attendance_providers.dart';
import 'package:centers_app/features/attendance/presentation/attendance_widgets.dart';
import 'package:centers_app/features/catalog/domain/catalog_models.dart';
import 'package:centers_app/features/catalog/presentation/catalog_providers.dart';
import 'package:centers_app/features/centers/presentation/center_providers.dart';
import 'package:centers_app/features/exams/domain/exam_models.dart';
import 'package:centers_app/features/exams/presentation/exam_providers.dart';
import 'package:centers_app/features/payments/presentation/payment_providers.dart';
import 'package:centers_app/features/students/presentation/students_screen.dart';
import 'package:centers_app/features/teachers/presentation/teacher_providers.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

/// Averages of a period: every exam, then every student, best first.
class GradesReportScreen extends ConsumerStatefulWidget {
  const new({required this.centerId, super.key});

  final String centerId;

  @override
  ConsumerState<GradesReportScreen> createState() => _GradesReportState();
}

class _GradesReportState extends ConsumerState<GradesReportScreen> {
  Period _period = (month: Month.of(centerToday()), range: null);
  String? _subject;
  String? _teacher;

  static String _percent(num? p) => p == null ? '—' : gradePercent(p);

  ExportTable _table(GradesReport r, String about) {
    final l10n = AppLocalizations.of(context);
    return (
      title: l10n.gradesReport,
      subtitle: [
        about,
        l10n.periodLine(l10n.day(_period.from), l10n.day(_period.to)),
        '${l10n.reportAverage}: ${_percent(r.average)}',
      ].join(' · '),
      headers: [
        l10n.columnNumber,
        l10n.columnName,
        l10n.columnExams,
        l10n.columnMissed,
        l10n.averageLabel,
      ],
      rows: [
        for (final s in r.students)
          [
            '${s.number}',
            s.name,
            '${s.graded}',
            '${s.missed}',
            _percent(s.average),
          ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final staff = ref.watch(centerIdProvider) == widget.centerId;
    final teachers = staff
        ? loadedOrEmpty(ref.watch(centerTeachersProvider))
        : const <TeacherOption>[];
    final subjects = [
      for (final s in attendanceSubjects(ref, widget.centerId))
        if (_teacher == null || s.teacherId == _teacher) s,
    ];
    final provider = gradesReportProvider((
      centerId: widget.centerId,
      from: _period.from,
      to: _period.to,
      subjectId: _subject,
      teacherId: _teacher,
    ));
    final value = ref.watch(provider);
    final report = switch (value.value) {
      Ok(:final value) when value.exams.isNotEmpty => value,
      _ => null,
    };
    final about = [
      subjects.where((s) => s.id == _subject).firstOrNull?.title ??
          l10n.allSubjects,
      ?teachers.where((t) => t.id == _teacher).firstOrNull?.name,
    ].join(' · ');
    return SecureScreen(
      child: Scaffold(
        appBar: AppBar(
          title: Text(l10n.gradesReport),
          actions: [
            if (report != null) ExportMenu(table: () => _table(report, about)),
          ],
        ),
        body: SafeArea(
          child: RefreshIndicator(
            onRefresh: () async => ref.invalidate(provider),
            child: CustomScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: [
                SliverList.list(
                  children: [
                    PeriodBar(
                      period: _period,
                      onChanged: (p) => setState(() => _period = p),
                    ),
                    if (teachers.length > 1)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                        child: DropdownButtonFormField<String?>(
                          initialValue: _teacher,
                          isExpanded: true,
                          decoration: InputDecoration(
                            labelText: l10n.roleTeacher,
                          ),
                          items: [
                            DropdownMenuItem(child: Text(l10n.allTeachers)),
                            for (final t in teachers)
                              DropdownMenuItem(
                                value: t.id,
                                child: Text(t.name),
                              ),
                          ],
                          onChanged: (v) => setState(() {
                            _teacher = v;
                            _subject = null;
                          }),
                        ),
                      ),
                    if (subjects.length > 1)
                      SubjectChips(
                        subjects: [for (final s in subjects) (s.id, s.title)],
                        selected: _subject,
                        onChanged: (id) => setState(() => _subject = id),
                      ),
                    if (report == null)
                      AsyncResultView(
                        value: value,
                        onRetry: () => ref.invalidate(provider),
                        isEmpty: (r) => r.exams.isEmpty,
                        empty: EmptyView(message: l10n.gradesReportEmpty),
                        builder: (_, _) => const SizedBox.shrink(),
                      )
                    else ...[
                      InfoTile(l10n.reportAverage, _percent(report.average)),
                      InfoTile(l10n.reportStudents, '${report.studentCount}'),
                      SectionTitle(l10n.reportExams),
                    ],
                  ],
                ),
                if (report != null) ...[
                  SliverList.builder(
                    itemCount: report.exams.length,
                    itemBuilder: (context, i) {
                      final e = report.exams[i];
                      return ListTile(
                        title: Text('${e.title} · ${_percent(e.average)}'),
                        subtitle: Text(
                          [
                            '${e.subject} · ${l10n.day(e.heldOn)}',
                            if (e.best != null)
                              l10n.reportRange(
                                _percent(e.best),
                                _percent(e.worst),
                              ),
                          ].join('\n'),
                        ),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => context.push(ExamRoutes.exam(e.id)),
                      );
                    },
                  ),
                  SliverToBoxAdapter(child: SectionTitle(l10n.studentsSection)),
                  if (report.studentCount > report.students.length)
                    SliverToBoxAdapter(
                      child: ListTile(
                        title: Text(
                          l10n.reportFirst('${report.students.length}'),
                        ),
                      ),
                    ),
                  SliverList.builder(
                    itemCount: report.students.length,
                    itemBuilder: (context, i) {
                      final s = report.students[i];
                      return ListTile(
                        title: Text('${s.name} · ${_percent(s.average)}'),
                        subtitle: Text(
                          [
                            '${s.number}',
                            l10n.reportStudentLine(
                              '${s.graded}',
                              '${s.missed}',
                            ),
                          ].join(' · '),
                        ),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => context.push(ExamRoutes.student(s.id)),
                      );
                    },
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
