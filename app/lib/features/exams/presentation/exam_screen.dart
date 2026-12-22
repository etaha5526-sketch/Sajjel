import 'dart:async';

import 'package:centers_app/core/error/failure.dart';
import 'package:centers_app/core/error/failure_message.dart';
import 'package:centers_app/core/export/table_export.dart';
import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/core/security/platform_security.dart';
import 'package:centers_app/core/time/center_time.dart';
import 'package:centers_app/core/widgets/actions.dart';
import 'package:centers_app/core/widgets/async_result_view.dart';
import 'package:centers_app/core/widgets/data_page.dart';
import 'package:centers_app/core/widgets/form_dialog.dart';
import 'package:centers_app/features/attendance/presentation/attendance_widgets.dart';
import 'package:centers_app/features/catalog/domain/catalog_models.dart';
import 'package:centers_app/features/exams/domain/exam_models.dart';
import 'package:centers_app/features/exams/domain/grade_queue.dart';
import 'package:centers_app/features/exams/presentation/exam_providers.dart';
import 'package:centers_app/features/exams/presentation/exams_screen.dart';
import 'package:centers_app/features/exams/presentation/grade_entry.dart';
import 'package:centers_app/features/payments/presentation/payment_providers.dart';
import 'package:centers_app/features/students/presentation/scan_screen.dart';
import 'package:centers_app/features/teachers/presentation/teacher_providers.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

/// One exam: its students with their grades. The teacher enters grades here.
class ExamScreen extends ConsumerStatefulWidget {
  const new({required this.id, super.key});

  final String id;

  @override
  ConsumerState<ExamScreen> createState() => _ExamState();
}

class _ExamState extends ConsumerState<ExamScreen> {
  late final GradeQueue _queue;
  late final AppLifecycleListener _lifecycle;
  bool _changed = false;
  bool _missingOnly = false;

  @override
  void initState() {
    super.initState();
    final repo = ref.read(examRepositoryProvider);
    _queue = GradeQueue((grades) => repo.saveGrades(widget.id, grades))
      ..addListener(_onQueue);
    // The phone may close the app any time after it is put away.
    _lifecycle = AppLifecycleListener(onHide: _queue.flush);
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _queue.dispose();
    super.dispose();
  }

  void _onQueue() {
    if (mounted) setState(() {});
  }

  void _reload() {
    _queue.forgetSaved();
    ref.invalidate(examSheetProvider(widget.id));
  }

  /// After a change that is already on the server.
  void _bump() => ref.read(examsVersionProvider.notifier).bump();

  void _queueGrade(GradeRow student, num? score, {bool remove = false}) {
    _changed = true;
    _queue.add((studentId: student.id, score: score, remove: remove));
  }

  /// True once entered: at once, or after the reason a published grade needs.
  Future<bool> _grade(ExamSheet e, GradeRow student, num? score) async {
    if (student.entered && student.score == score) return true;
    if (!e.published || !student.entered) {
      _queueGrade(student, score);
      return true;
    }
    return await _change(e, student, score: (value: score));
  }

  /// Asks for the grade, unless [score] is already known, and for the reason
  /// when the student has seen the old one.
  Future<bool> _change(
    ExamSheet e,
    GradeRow student, {
    ({num? value})? score,
    BuildContext? over,
  }) async {
    final l10n = AppLocalizations.of(context);
    final needsReason = e.published && student.entered;
    var text = switch (student.score) {
      final old? => scoreText(old),
      null => '',
    };
    var absent = student.entered && student.score == null;
    var reason = '';
    num? value() => score != null
        ? score.value
        : absent
        ? null
        : parseScore(text, e.maxScore);
    final saved = await showFormDialog<void>(
      over ?? context,
      title: student.entered ? l10n.editGrade : l10n.enterGrade,
      action: l10n.recordGrade,
      fields: (update) => [
        Text(
          [
            '${student.number}',
            student.name,
            if (student.entered)
              l10n.alreadyScored(
                student.score == null
                    ? l10n.didNotSit
                    : scoreText(student.score!),
              ),
          ].join(' · '),
        ),
        if (score != null)
          Text(
            score.value == null
                ? l10n.didNotSit
                : '${l10n.scoreLabel}: ${scoreText(score.value!)}',
          )
        else ...[
          if (!absent)
            FormInput(
              label: '${l10n.scoreLabel} ${l10n.outOf(scoreText(e.maxScore))}',
              initial: text,
              numeric: true,
              autofocus: true,
              validator: (v) => parseScore(v ?? '', e.maxScore) == null
                  ? l10n.scoreRule(scoreText(e.maxScore))
                  : null,
              onChanged: (v) => text = v,
            ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(l10n.didNotSit),
            value: absent,
            onChanged: (on) => update(() => absent = on),
          ),
        ],
        if (needsReason) ...[
          Text(l10n.gradePublishedNote),
          ReasonInput(onChanged: (v) => reason = v),
        ],
      ],
      save: () async {
        if (!needsReason) {
          _queueGrade(student, value());
          return const Ok(null);
        }
        return await ref.read(examRepositoryProvider).saveGrades(widget.id, [
          (studentId: student.id, score: value(), remove: false),
        ], reason: reason.trim());
      },
    );
    if (saved == null) return false;
    if (needsReason && mounted) {
      _bump();
      _reload();
    }
    return true;
  }

  Future<void> _remove(ExamSheet e, GradeRow student) async {
    final l10n = AppLocalizations.of(context);
    final body = l10n.removeGradeBody(
      student.name,
      student.score == null ? l10n.didNotSit : scoreText(student.score!),
    );
    if (!e.published) {
      final sure = await confirmAction(
        context,
        title: l10n.removeGrade,
        body: body,
        action: l10n.removeGrade,
      );
      if (sure && mounted) _queueGrade(student, null, remove: true);
      return;
    }
    var reason = '';
    final removed = await showFormDialog<void>(
      context,
      title: l10n.removeGrade,
      action: l10n.removeGrade,
      fields: (_) => [Text(body), ReasonInput(onChanged: (v) => reason = v)],
      save: () => ref.read(examRepositoryProvider).saveGrades(widget.id, [
        (studentId: student.id, score: null, remove: true),
      ], reason: reason.trim()),
    );
    if (removed == null || !mounted) return;
    _bump();
    _reload();
  }

  Future<void> _scan() => Navigator.push(
    context,
    MaterialPageRoute<void>(
      builder: (_) => ScanScreen(
        onStudent: (context, scanned) async {
          final e = _sheet;
          final row = e == null
              ? null
              : _rows(e).where((r) => r.id == scanned.id).firstOrNull;
          if (e == null || row == null) {
            ScaffoldMessenger.of(context)
              ..removeCurrentSnackBar()
              ..showSnackBar(
                SnackBar(
                  content: Text(
                    AppLocalizations.of(context)
                        .examStudentUnknown(scanned.name),
                  ),
                ),
              );
            return;
          }
          await _change(e, row, over: context);
        },
      ),
    ),
  );

  Future<void> _publish(ExamSheet e) async {
    final l10n = AppLocalizations.of(context);
    // The students must not see less than what is on this screen.
    if (!await _saveAll()) return;
    final left = _rows(e).where((r) => !r.entered).length;
    if (!mounted) return;
    final sure = await confirmAction(
      context,
      title: l10n.publishExam,
      body: [
        l10n.publishExamBody,
        if (left > 0) l10n.publishExamLeft('$left'),
      ].join('\n\n'),
      action: l10n.publishExam,
    );
    if (!sure || !mounted) return;
    final result = await ref.read(examRepositoryProvider).publish(widget.id);
    if (!mounted) return;
    reportResult(
      context,
      result,
      l10n.examPublishedDone,
      conflict: l10n.publishExamConflict,
    );
    _bump();
    _reload();
  }

  /// False, with a message, when some grades could not be saved.
  Future<bool> _saveAll() async {
    await _queue.flush();
    if (!mounted) return false;
    if (_queue.unsaved == 0) return true;
    final failure = _queue.failure ?? const NetworkFailure();
    reportResult(context, Err(failure), '');
    return false;
  }

  Future<void> _delete(ExamSheet e) async {
    final l10n = AppLocalizations.of(context);
    final sure = await confirmAction(
      context,
      title: l10n.deleteExam,
      body: l10n.deleteExamBody(
        e.title,
        '${_rows(e).where((r) => r.entered).length}',
      ),
      action: l10n.deleteExam,
    );
    if (!sure || !mounted) return;
    final result = await ref.read(examRepositoryProvider).delete(widget.id);
    if (!mounted) return;
    if (reportResult(context, result, l10n.examDeleted)) {
      _changed = false;
      _bump();
      context.pop();
    }
  }

  Future<void> _edit(ExamSheet e) async {
    // The new maximum is checked against every grade.
    if (!await _saveAll() || !mounted) return;
    final overview = await ref.read(teacherOverviewProvider.future);
    if (!mounted) return;
    final subjects = switch (overview) {
      Ok(:final value) => [for (final c in value.centers) ...c.subjects],
      Err() => const <Subject>[],
    };
    final id = await editExam(context, ref, subjects: subjects, exam: e);
    if (id != null && mounted) _reload();
  }

  void _showStudent(ExamSheet e, GradeRow r) {
    final l10n = AppLocalizations.of(context);
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheet) {
        Widget action(IconData icon, String text, VoidCallback run) => ListTile(
          leading: Icon(icon),
          title: Text(text),
          onTap: () {
            Navigator.pop(sheet);
            run();
          },
        );
        return SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(title: Text(r.name), subtitle: Text('${r.number}')),
              if (e.canGrade)
                action(
                  Icons.edit,
                  r.entered ? l10n.editGrade : l10n.enterGrade,
                  () => _change(e, r),
                ),
              if (e.canGrade && r.entered)
                action(
                  Icons.delete_outline,
                  l10n.removeGrade,
                  () => _remove(e, r),
                ),
              if (r.changed)
                action(
                  Icons.history,
                  l10n.gradeHistory,
                  () => showDialog<void>(
                    context: context,
                    builder: (_) => _History(examId: widget.id, student: r),
                  ),
                ),
              action(
                Icons.insights,
                l10n.studentGrades,
                () => context.push(ExamRoutes.student(r.id)),
              ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _leave() async {
    final l10n = AppLocalizations.of(context);
    await _queue.flush();
    if (!mounted) return;
    if (_queue.unsaved > 0) {
      final sure = await confirmAction(
        context,
        title: l10n.leaveUnsavedTitle,
        body: l10n.leaveUnsavedBody('${_queue.unsaved}'),
        action: l10n.leaveAnyway,
      );
      if (!sure || !mounted) return;
    }
    Navigator.pop(context);
  }

  ExamSheet? get _sheet => switch (ref.read(examSheetProvider(widget.id))) {
    AsyncValue(value: Ok(:final value)) => value,
    _ => null,
  };

  /// The sheet with everything entered here since it was loaded.
  List<GradeRow> _rows(ExamSheet e) => [
    for (final s in e.students) s.after(_queue.entry(s.id)),
  ];

  ExportTable _table(ExamSheet e, List<GradeRow> rows) {
    final l10n = AppLocalizations.of(context);
    final ranks = rankGrades(rows);
    return (
      title: e.title,
      subtitle: [
        e.subject,
        ?e.group,
        ?e.teacher,
        l10n.day(e.heldOn),
        l10n.outOf(scoreText(e.maxScore)),
      ].join(' · '),
      headers: [
        l10n.columnNumber,
        l10n.columnName,
        l10n.scoreLabel,
        l10n.rankColumn,
      ],
      rows: [
        for (final r in rows)
          [
            '${r.number}',
            r.name,
            _score(l10n, r),
            '${ranks[r.id]?.rank ?? ''}',
          ],
      ],
    );
  }

  static String _score(AppLocalizations l10n, GradeRow r) => !r.entered
      ? l10n.noGradeYet
      : r.score == null
      ? l10n.didNotSit
      : scoreText(r.score!);

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final value = ref.watch(examSheetProvider(widget.id));
    if (value.value case Ok(value: final e)) return _page(l10n, e);
    return DataPage<ExamSheet>(
      title: l10n.examsSection,
      value: value,
      onRefresh: _reload,
      builder: (_, _) => const [],
    );
  }

  Widget _page(AppLocalizations l10n, ExamSheet e) {
    final all = _rows(e);
    final byNumber = {for (final r in all) r.number: r};
    final ranks = rankGrades(all);
    final sat = [for (final r in all) ?r.score];
    final entered = all.where((r) => r.entered).length;
    final shown = _missingOnly
        ? [
            for (final r in all)
              if (!r.entered) r,
          ]
        : all;
    return PopScope(
      canPop: _queue.unsaved == 0,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) {
          unawaited(_leave());
        } else if (_changed) {
          _changed = false;
          _bump();
        }
      },
      child: SecureScreen(
        child: Scaffold(
          appBar: AppBar(
            title: Text(e.title),
            actions: [
              ExportMenu(table: () => _table(e, _rows(e))),
              if (e.canEdit)
                PopupMenuButton<VoidCallback>(
                  onSelected: (run) => run(),
                  itemBuilder: (_) => [
                    PopupMenuItem(
                      value: () => _edit(e),
                      child: Text(l10n.editExam),
                    ),
                    PopupMenuItem(
                      value: () => _delete(e),
                      child: Text(l10n.deleteExam),
                    ),
                  ],
                ),
            ],
          ),
          body: SafeArea(
            child: RefreshIndicator(
              onRefresh: () async => _reload(),
              child: CustomScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                slivers: [
                  SliverToBoxAdapter(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        ListTile(
                          leading: Icon(
                            e.published ? Icons.visibility : Icons.edit_note,
                          ),
                          title: Text([e.subject, ?e.group].join(' · ')),
                          subtitle: Text(
                            [
                              [
                                l10n.day(e.heldOn),
                                l10n.outOf(scoreText(e.maxScore)),
                              ].join(' · '),
                              if (e.published)
                                l10n.examPublished
                              else
                                l10n.examNotPublished,
                              l10n.examTotals(
                                '${sat.length}',
                                '${entered - sat.length}',
                                '${all.length - entered}',
                              ),
                              if (sat.isNotEmpty)
                                '${l10n.averageLabel}: ${_average(sat)}',
                            ].join('\n'),
                          ),
                        ),
                        if (e.canEdit && !e.canGrade)
                          ListTile(
                            leading: const Icon(Icons.event),
                            title: Text(l10n.examNotHeld),
                          ),
                        if (e.canGrade) ...[
                          GradeEntryBar(
                            maxScore: e.maxScore,
                            find: (number) => byNumber[number],
                            onGrade: (student, score) =>
                                _grade(e, student, score),
                            onScan: _scan,
                          ),
                          _SaveState(queue: _queue, active: _changed),
                          for (final r in _queue.refused)
                            ListTile(
                              leading: Icon(
                                Icons.error_outline,
                                color: Theme.of(context).colorScheme.error,
                              ),
                              title: Text(
                                l10n.gradeRefused(
                                  all
                                          .where(
                                            (s) => s.id == r.entry.studentId,
                                          )
                                          .firstOrNull
                                          ?.name ??
                                      '',
                                  l10n.gradeRefusedReason,
                                ),
                              ),
                            ),
                          if (!e.published && entered > 0)
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 8,
                              ),
                              child: OutlinedButton.icon(
                                onPressed: () => _publish(e),
                                icon: const Icon(Icons.campaign),
                                label: Text(l10n.publishExam),
                              ),
                            ),
                        ],
                        SwitchListTile(
                          title: Text(l10n.onlyWithoutGrade),
                          value: _missingOnly,
                          onChanged: (on) => setState(() => _missingOnly = on),
                        ),
                        if (shown.isEmpty)
                          EmptyView(
                            message: all.isEmpty
                                ? l10n.noStudents
                                : l10n.allGraded,
                          ),
                      ],
                    ),
                  ),
                  SliverList.builder(
                    itemCount: shown.length,
                    itemBuilder: (context, i) {
                      final r = shown[i];
                      final rank = ranks[r.id];
                      return ListTile(
                        title: Text(r.name),
                        subtitle: Text(
                          [
                            '${r.number}',
                            if (rank != null) rankText(l10n, rank),
                          ].join(' · '),
                        ),
                        trailing: ConstrainedBox(
                          constraints: BoxConstraints(
                            maxWidth: MediaQuery.sizeOf(context).width * .4,
                          ),
                          child: Text(
                            _score(l10n, r),
                            textAlign: TextAlign.end,
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                        ),
                        onTap: () => _showStudent(e, r),
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  static String _average(List<num> scores) {
    final sum = scores.fold<num>(0, (a, b) => a + b);
    return scoreText((sum * 100 / scores.length).round() / 100);
  }
}

/// Says whether what was typed is on the server.
class _SaveState extends StatelessWidget {
  const new({required this.queue, required this.active});

  final GradeQueue queue;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final failure = queue.failure;
    final count = '${queue.unsaved}';
    if (!active) return const SizedBox.shrink();
    return Semantics(
      liveRegion: failure != null,
      child: ListTile(
        dense: true,
        leading: Icon(
          failure != null
              ? Icons.cloud_off
              : queue.unsaved > 0
              ? Icons.cloud_upload
              : Icons.cloud_done,
        ),
        title: Text(
          failure != null
              ? l10n.gradesFailed(count, failureMessage(l10n, failure))
              : queue.unsaved > 0
              ? l10n.gradesUnsaved(count)
              : l10n.gradesSaved,
        ),
        trailing: failure == null
            ? null
            : TextButton(
                onPressed: () => unawaited(queue.flush()),
                child: Text(l10n.retry),
              ),
      ),
    );
  }
}

class _History extends ConsumerStatefulWidget {
  const new({required this.examId, required this.student});

  final String examId;
  final GradeRow student;

  @override
  ConsumerState<_History> createState() => _HistoryState();
}

class _HistoryState extends ConsumerState<_History> {
  late Future<Result<List<GradeChange>>> _load = _fetch();

  Future<Result<List<GradeChange>>> _fetch() => ref
      .read(examRepositoryProvider)
      .history(widget.examId, widget.student.id);

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final time = CenterTime();
    String score(num? s) => s == null ? l10n.didNotSit : scoreText(s);
    return AlertDialog(
      title: Text(l10n.gradeOf(widget.student.name)),
      scrollable: true,
      content: FutureBuilder(
        future: _load,
        builder: (context, state) => switch (state.data) {
          null => const Center(child: CircularProgressIndicator()),
          Err(:final failure) => ErrorView(
            failure: failure,
            onRetry: () => setState(() => _load = _fetch()),
          ),
          Ok(value: []) => Text(l10n.gradeHistoryEmpty),
          Ok(:final value) => Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final c in value)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    c.removed
                        ? l10n.gradeRemoved(score(c.from))
                        : l10n.gradeFromTo(score(c.from), score(c.to)),
                  ),
                  subtitle: Text(
                    [
                      time.date(c.at, l10n.localeName),
                      time.time(c.at, l10n.localeName),
                      ?c.by,
                      ?c.reason,
                    ].join('\n'),
                  ),
                ),
            ],
          ),
        },
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(MaterialLocalizations.of(context).closeButtonLabel),
        ),
      ],
    );
  }
}
