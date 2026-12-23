import 'dart:async';

import 'package:centers_app/core/security/platform_security.dart';
import 'package:centers_app/core/theme/app_accents.dart';
import 'package:centers_app/core/uuid.dart';
import 'package:centers_app/core/widgets/actions.dart';
import 'package:centers_app/core/widgets/form_dialog.dart';
import 'package:centers_app/core/widgets/icon_badge.dart';
import 'package:centers_app/core/widgets/paged_list.dart';
import 'package:centers_app/features/attendance/presentation/attendance_providers.dart';
import 'package:centers_app/features/catalog/domain/catalog_models.dart';
import 'package:centers_app/features/centers/presentation/center_providers.dart';
import 'package:centers_app/features/exams/domain/exam_models.dart';
import 'package:centers_app/features/exams/domain/exam_repository.dart';
import 'package:centers_app/features/exams/presentation/exam_providers.dart';
import 'package:centers_app/features/payments/presentation/payment_providers.dart';
import 'package:centers_app/features/students/presentation/students_screen.dart';
import 'package:centers_app/features/teachers/presentation/teacher_providers.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

/// The exams of a center, newest first. The teacher sees those of his own
/// subjects and adds new ones; the owner and staff only read.
class ExamsScreen extends ConsumerStatefulWidget {
  const new({required this.centerId, super.key});

  final String centerId;

  @override
  ConsumerState<ExamsScreen> createState() => _ExamsState();
}

class _ExamsState extends ConsumerState<ExamsScreen> {
  final _list = GlobalKey<PagedListState<ExamRow>>();
  String? _subject;

  Future<void> _add(List<Subject> subjects) async {
    final id = await editExam(
      context,
      ref,
      subjects: subjects,
      subjectId: _subject,
    );
    if (id != null && mounted) await context.push(ExamRoutes.exam(id));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final teacher = ref.watch(centerIdProvider) != widget.centerId;
    final subjects = attendanceSubjects(ref, widget.centerId);
    ref.listen(examsVersionProvider, (_, _) {
      unawaited(_list.currentState?.refresh());
    });
    return SecureScreen(
      child: Scaffold(
        appBar: AppBar(
          title: Text(l10n.examsSection),
          actions: [
            IconButton(
              tooltip: l10n.gradesReport,
              icon: const Icon(Icons.leaderboard),
              onPressed: () => context.push(ExamRoutes.report(widget.centerId)),
            ),
          ],
        ),
        floatingActionButton: teacher && subjects.isNotEmpty
            ? FloatingActionButton.extended(
                onPressed: () => _add(subjects),
                icon: const Icon(Icons.add),
                label: Text(l10n.newExam),
              )
            : null,
        body: SafeArea(
          child: Column(
            children: [
              if (subjects.length > 1)
                SubjectChips(
                  subjects: [for (final s in subjects) (s.id, s.title)],
                  selected: _subject,
                  onChanged: (id) {
                    setState(() => _subject = id);
                    unawaited(_list.currentState?.refresh());
                  },
                ),
              Expanded(
                child: PagedList<ExamRow>(
                  key: _list,
                  pageSize: ExamRepository.pageSize,
                  emptyMessage: l10n.noExams,
                  load: (after) => ref
                      .read(examRepositoryProvider)
                      .exams(
                        widget.centerId,
                        subjectId: _subject,
                        after: after,
                      ),
                  itemBuilder: (context, e) => ListTile(
                    leading: const IconBadge(
                      Icons.quiz_rounded,
                      AppAccent.violet,
                    ),
                    title: Text(e.title),
                    subtitle: Text(
                      [
                        [e.subject, ?e.group].join(' · '),
                        [
                          l10n.day(e.heldOn),
                          l10n.outOf(scoreText(e.maxScore)),
                        ].join(' · '),
                        if (e.average case final average?)
                          l10n.gradedLine('${e.graded}', scoreText(average))
                        else
                          l10n.gradedNone,
                        if (!e.published) l10n.examNotPublished,
                      ].join('\n'),
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => context.push(ExamRoutes.exam(e.id)),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Makes a new exam, or changes [exam]. Returns its id when saved.
Future<String?> editExam(
  BuildContext context,
  WidgetRef ref, {
  required List<Subject> subjects,
  String? subjectId,
  ExamSheet? exam,
}) async {
  final l10n = AppLocalizations.of(context);
  // One id for the whole dialog: pressing again after a lost answer is safe.
  final id = exam?.id ?? newUuid();
  final today = DateTime.parse(centerToday());
  var subject =
      exam?.subjectId ??
      subjectId ??
      (subjects.length == 1 ? subjects.single.id : null);
  var group = exam?.groupId;
  var title = exam?.title ?? '';
  var max = exam == null ? '' : scoreText(exam.maxScore);
  var date = exam == null ? today : DateTime.parse(exam.heldOn);
  final locked = exam?.published ?? false;
  final saved = await showFormDialog<void>(
    context,
    title: exam == null ? l10n.newExam : l10n.editExam,
    conflict: l10n.examConflict,
    fields: (update) {
      final groups =
          subjects.where((s) => s.id == subject).firstOrNull?.groups ??
          const <SubjectGroup>[];
      return [
        if (exam == null && subjects.length > 1)
          DropdownButtonFormField<String>(
            initialValue: subject,
            isExpanded: true,
            decoration: InputDecoration(labelText: l10n.subjectTitle),
            validator: (v) => v == null ? l10n.fieldRequired : null,
            items: [
              for (final s in subjects)
                DropdownMenuItem(value: s.id, child: Text(s.title)),
            ],
            onChanged: (v) => update(() {
              subject = v;
              group = null;
            }),
          ),
        FormInput(
          label: l10n.examTitleLabel,
          initial: title,
          validator: (v) {
            final length = (v ?? '').trim().length;
            return length < 2 || length > 80 ? l10n.examTitleRule : null;
          },
          onChanged: (v) => title = v,
        ),
        if (locked)
          Text(l10n.maxScoreLocked)
        else
          FormInput(
            label: l10n.maxScoreLabel,
            initial: max,
            numeric: true,
            validator: (v) {
              final n = parseScore(v ?? '', 1000);
              return n == null || n < 1 ? l10n.maxScoreRule : null;
            },
            onChanged: (v) => max = v,
          ),
        if (groups.isNotEmpty)
          DropdownButtonFormField<String?>(
            key: ValueKey(subject),
            initialValue: groups.any((g) => g.id == group) ? group : null,
            isExpanded: true,
            decoration: InputDecoration(labelText: l10n.groupLabel),
            items: [
              DropdownMenuItem(child: Text(l10n.wholeSubject)),
              for (final g in groups)
                DropdownMenuItem(value: g.id, child: Text(g.name)),
            ],
            onChanged: (v) => group = v,
          ),
        OutlinedButton.icon(
          onPressed: () async {
            final picked = await showDatePicker(
              context: context,
              initialDate: date,
              firstDate: DateTime(today.year - 1, today.month, today.day),
              lastDate: DateTime(today.year + 1, today.month, today.day),
            );
            if (picked != null) update(() => date = picked);
          },
          icon: const Icon(Icons.event),
          label: Text(
            l10n.examDate(DateFormat.yMMMd(l10n.localeName).format(date)),
          ),
        ),
      ];
    },
    save: () => ref.read(examRepositoryProvider).save(id, (
      subjectId: subject!,
      groupId: group,
      title: title.trim(),
      maxScore: parseScore(max, 1000)!,
      heldOn: DateFormat('yyyy-MM-dd', 'en').format(date),
    )),
  );
  if (saved == null || !context.mounted) return null;
  reportResult(context, saved, l10n.saved);
  ref.read(examsVersionProvider.notifier).bump();
  return id;
}
