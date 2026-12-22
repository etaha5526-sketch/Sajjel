import 'package:centers_app/core/export/table_export.dart';
import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/core/security/platform_security.dart';
import 'package:centers_app/core/time/center_time.dart';
import 'package:centers_app/core/uuid.dart';
import 'package:centers_app/core/widgets/actions.dart';
import 'package:centers_app/core/widgets/async_result_view.dart';
import 'package:centers_app/core/widgets/data_page.dart';
import 'package:centers_app/core/widgets/form_dialog.dart';
import 'package:centers_app/features/attendance/presentation/attendance_widgets.dart';
import 'package:centers_app/features/centers/domain/center_models.dart';
import 'package:centers_app/features/centers/presentation/center_providers.dart';
import 'package:centers_app/features/exams/domain/exam_models.dart';
import 'package:centers_app/features/exams/presentation/exam_providers.dart';
import 'package:centers_app/features/exams/presentation/progress_chart.dart';
import 'package:centers_app/features/payments/presentation/payment_providers.dart';
import 'package:centers_app/features/students/presentation/students_screen.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

/// A student's grades over time, and what his teachers wrote. Without an [id]
/// the signed-in student: his own grade and rank, nothing about others.
class StudentProgressScreen extends ConsumerStatefulWidget {
  const new({this.id, super.key});

  final String? id;

  @override
  ConsumerState<StudentProgressScreen> createState() => _ProgressState();
}

class _ProgressState extends ConsumerState<StudentProgressScreen> {
  String? _subject;

  bool get _self => widget.id == null;

  static String _score(AppLocalizations l10n, StudentExam e) => e.score == null
      ? l10n.didNotSit
      : '${scoreText(e.score!)} / ${scoreText(e.maxScore)}';

  /// The latest exam against the one before it, in the same subject.
  Widget? _comparison(AppLocalizations l10n, List<StudentExam> exams) {
    final sat = [for (final e in exams) ?e.percent];
    if (sat.length < 2) return null;
    final change = sat[0] - sat[1];
    final (icon, text) = switch (change) {
      > 0.05 => (Icons.trending_up, l10n.betterThanLast(gradePercent(change))),
      < -0.05 => (
        Icons.trending_down,
        l10n.worseThanLast(gradePercent(-change)),
      ),
      _ => (Icons.trending_flat, l10n.sameAsLast),
    };
    return ListTile(
      // Points the way the chart runs.
      leading: Icon(icon, textDirection: TextDirection.ltr),
      title: Text(text),
    );
  }

  ExportTable _table(StudentExams s, List<StudentExam> exams) {
    final l10n = AppLocalizations.of(context);
    return (
      title: '${s.name} · ${s.number}',
      subtitle: l10n.studentGrades,
      headers: [
        l10n.columnDate,
        l10n.subjectTitle,
        l10n.examTitleLabel,
        l10n.scoreLabel,
        l10n.rankColumn,
        if (!_self) l10n.averageLabel,
      ],
      rows: [
        for (final e in exams)
          [
            l10n.day(e.heldOn),
            e.subject,
            e.title,
            _score(l10n, e),
            if (e.rank case final rank?) rankText(l10n, rank) else '',
            if (!_self)
              if (e.average case final a?) scoreText(a) else '',
          ],
      ],
    );
  }

  Future<void> _editNote(
    List<SubjectName> subjects, [
    TeacherNote? note,
  ]) async {
    final l10n = AppLocalizations.of(context);
    // One id for the whole dialog: pressing again after a lost answer is safe.
    final id = note?.id ?? newUuid();
    var subject = note?.subjectId ?? _subject;
    if (note == null && !subjects.any((s) => s.id == subject)) {
      subject = subjects.length == 1 ? subjects.single.id : null;
    }
    var body = note?.body ?? '';
    var student = note?.visibleToStudent ?? false;
    var guardian = note?.inGuardianReport ?? false;
    final saved = await showFormDialog<void>(
      context,
      title: note == null ? l10n.addNote : l10n.editNote,
      fields: (update) => [
        if (note == null && subjects.length > 1)
          DropdownButtonFormField<String>(
            initialValue: subject,
            isExpanded: true,
            decoration: InputDecoration(labelText: l10n.subjectTitle),
            validator: (v) => v == null ? l10n.fieldRequired : null,
            items: [
              for (final s in subjects)
                DropdownMenuItem(value: s.id, child: Text(s.title)),
            ],
            onChanged: (v) => subject = v,
          ),
        FormInput(
          label: l10n.noteLabel,
          initial: body,
          helper: l10n.noteCenterSees,
          lines: 4,
          validator: (v) {
            final length = (v ?? '').trim().length;
            return length < 2 || length > 1000 ? l10n.noteRule : null;
          },
          onChanged: (v) => body = v,
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(l10n.noteToStudent),
          value: student,
          onChanged: (on) => update(() => student = on),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(l10n.noteToGuardian),
          value: guardian,
          onChanged: (on) => update(() => guardian = on),
        ),
      ],
      save: () => ref.read(examRepositoryProvider).saveNote(id, (
        studentId: widget.id!,
        subjectId: subject!,
        body: body.trim(),
        inGuardianReport: guardian,
        visibleToStudent: student,
      )),
    );
    if (saved == null || !mounted) return;
    reportResult(context, saved, l10n.saved);
    ref.invalidate(studentNotesProvider(widget.id));
  }

  Future<void> _deleteNote(TeacherNote note) async {
    final l10n = AppLocalizations.of(context);
    final sure = await confirmAction(
      context,
      title: l10n.deleteNote,
      body: l10n.deleteNoteBody,
      action: l10n.deleteNote,
    );
    if (!sure || !mounted) return;
    final result = await ref.read(examRepositoryProvider).deleteNote(note.id);
    if (!mounted) return;
    reportResult(context, result, l10n.saved);
    ref.invalidate(studentNotesProvider(widget.id));
  }

  List<Widget> _notes(AppLocalizations l10n, List<SubjectName> subjects) {
    final value = ref.watch(studentNotesProvider(widget.id));
    final notes = switch (value.value) {
      Ok(:final value) => value,
      _ => null,
    };
    if (_self && (notes == null || notes.isEmpty)) return const [];
    final time = CenterTime();
    return [
      SectionTitle(l10n.teacherNotes),
      if (subjects.isNotEmpty)
        ListTile(
          leading: const Icon(Icons.add),
          title: Text(l10n.addNote),
          onTap: () => _editNote(subjects),
        ),
      if (notes == null)
        AsyncResultView(
          value: value,
          onRetry: () => ref.invalidate(studentNotesProvider(widget.id)),
          builder: (_, _) => const SizedBox.shrink(),
        )
      else if (notes.isEmpty)
        ListTile(title: Text(l10n.noNotes)),
      for (final n in notes ?? const <TeacherNote>[])
        ListTile(
          isThreeLine: true,
          title: Text(n.body),
          subtitle: Text(
            [
              '${n.teacher} · ${n.subject}',
              time.date(n.createdAt, l10n.localeName),
              if (n.visibleToStudent ?? false) l10n.noteSeenByStudent,
              if (n.inGuardianReport ?? false) l10n.noteInReport,
            ].join('\n'),
          ),
          trailing: n.mine
              ? PopupMenuButton<VoidCallback>(
                  onSelected: (run) => run(),
                  itemBuilder: (_) => [
                    PopupMenuItem(
                      value: () => _editNote(subjects, n),
                      child: Text(l10n.editNote),
                    ),
                    PopupMenuItem(
                      value: () => _deleteNote(n),
                      child: Text(l10n.deleteNote),
                    ),
                  ],
                )
              : null,
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final value = ref.watch(studentExamsProvider(widget.id));
    final loaded = switch (value.value) {
      Ok(:final value) => value,
      _ => null,
    };
    final subjects = loaded?.subjects ?? const <SubjectName>[];
    // One subject at a time: a chart of two would compare unlike exams.
    final subject = subjects.any((s) => s.id == _subject)
        ? _subject
        : subjects.firstOrNull?.id;
    final exams = [
      for (final e in loaded?.exams ?? const <StudentExam>[])
        if (e.subjectId == subject) e,
    ];
    // Staff who read exams only may not read the notes.
    final staff = ref.watch(centerIdProvider) != null;
    final seesNotes =
        _self ||
        !staff ||
        canDo(ref, StaffPermission.guardiansManage) ||
        canDo(ref, StaffPermission.reportsView);
    return SecureScreen(
      child: DataPage<StudentExams>(
        title: _self ? l10n.myGrades : loaded?.name ?? l10n.studentGrades,
        value: value,
        onRefresh: () => ref
          ..invalidate(studentExamsProvider(widget.id))
          ..invalidate(studentNotesProvider(widget.id)),
        actions: [
          if (loaded != null && exams.isNotEmpty)
            ExportMenu(table: () => _table(loaded, exams)),
        ],
        header: subjects.length > 1
            ? SubjectChips(
                subjects: [for (final s in subjects) (s.id, s.title)],
                selected: subject,
                onChanged: (id) => setState(() => _subject = id ?? subject),
              )
            : null,
        builder: (context, s) => [
          if (exams.isEmpty) EmptyView(message: l10n.noGrades),
          ?_comparison(l10n, exams),
          ProgressChart(exams: exams, self: _self),
          for (final e in exams)
            ListTile(
              title: Text(e.title),
              subtitle: Text(
                [
                  l10n.day(e.heldOn),
                  [
                    if (e.percent case final p?) gradePercent(p),
                    if (e.rank case final rank?) rankText(l10n, rank),
                  ].join(' · '),
                  if (e.average case final average?)
                    l10n.examAverageLine(scoreText(average)),
                  if (!e.published) l10n.examNotPublished,
                ].where((line) => line.isNotEmpty).join('\n'),
              ),
              trailing: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: MediaQuery.sizeOf(context).width * .4,
                ),
                child: Text(
                  _score(l10n, e),
                  textDirection: e.score == null ? null : TextDirection.ltr,
                  textAlign: TextAlign.end,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
            ),
          if (seesNotes) ..._notes(l10n, s.noteSubjects),
        ],
      ),
    );
  }
}
