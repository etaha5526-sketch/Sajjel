import 'package:centers_app/core/error/failure.dart';
import 'package:centers_app/core/error/failure_message.dart';
import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/core/widgets/actions.dart';
import 'package:centers_app/features/catalog/presentation/catalog_providers.dart';
import 'package:centers_app/features/students/domain/student_import.dart';
import 'package:centers_app/features/students/domain/student_models.dart';
import 'package:centers_app/features/students/domain/student_repository.dart';
import 'package:centers_app/features/students/presentation/student_forms.dart';
import 'package:centers_app/features/students/presentation/student_providers.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

/// Adds students from an Excel or CSV file: choose, check, then add.
class ImportScreen extends ConsumerStatefulWidget {
  const new({super.key});

  /// More rows than this must be split into files.
  static const max = 5000;

  @override
  ConsumerState<ImportScreen> createState() => _ImportScreenState();
}

class _ImportScreenState extends ConsumerState<ImportScreen> {
  final _form = GlobalKey<FormState>();
  List<ImportRow>? _rows;
  String? _problem;
  SubjectChoice? _into;

  bool _running = false;
  int _sent = 0;
  int _added = 0;
  int _existing = 0;
  final _refused = <int, RowProblem>{};
  Failure? _failure;

  List<ImportRow> get _good => [
    for (final r in _rows ?? const <ImportRow>[])
      if (r.problem == null) r,
  ];

  Future<void> _pick() async {
    final l10n = AppLocalizations.of(context);
    List<ImportRow>? rows;
    String? problem;
    try {
      rows = await ref.read(studentFilesProvider).pickStudents();
      if (rows == null) return;
      if (rows.isEmpty) problem = l10n.fileEmpty;
      if (rows.length > ImportScreen.max) {
        problem = l10n.fileTooManyRows(ImportScreen.max);
      }
    } on NoNameColumnException {
      problem = l10n.fileNoNameColumn;
    } on Object {
      problem = l10n.fileUnreadable;
    }
    if (!mounted) return;
    setState(() {
      _rows = problem == null ? rows : null;
      _problem = problem;
      _sent = _added = _existing = 0;
      _refused.clear();
      _failure = null;
    });
  }

  /// Continues after the last chunk that was answered. A chunk whose answer
  /// was lost is sent again safely.
  Future<void> _send() async {
    if (!_form.currentState!.validate()) return;
    setState(() {
      _running = true;
      _failure = null;
    });
    final good = _good;
    while (_sent < good.length) {
      final chunk = good
          .skip(_sent)
          .take(StudentRepository.importChunk)
          .toList();
      final result = await ref
          .read(studentRepositoryProvider)
          .import(chunk, into: _into);
      if (!mounted) return;
      if (result case Ok(:final value)) {
        setState(() {
          _sent += chunk.length;
          for (final r in value) {
            if (r.problem case final p?) {
              _refused[r.line] = p;
            } else if (r.added) {
              _added++;
            } else {
              _existing++;
            }
          }
        });
      } else if (result case Err(:final failure)) {
        _failure = failure;
        break;
      }
    }
    setState(() => _running = false);
    studentChanged(ref);
  }

  String _problemText(AppLocalizations l10n, RowProblem p) => switch (p) {
    RowProblem.name => l10n.rowName,
    RowProblem.phone => l10n.rowPhone,
    RowProblem.grade => l10n.rowGrade,
    RowProblem.notes => l10n.notesTooLong,
    RowProblem.guardian => l10n.rowGuardian,
    RowProblem.number => l10n.rowNumber,
    RowProblem.numberTaken => l10n.studentNumberTaken,
  };

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final rows = _rows;
    final good = _good;
    final failure = _failure;
    final finished = rows != null && !_running && _sent == good.length;
    final bad = {
      for (final r in rows ?? const <ImportRow>[]) r.line: ?r.problem,
      ..._refused,
    };
    final lines = bad.keys.toList()..sort();
    return PopScope(
      canPop: !_running,
      child: Scaffold(
        appBar: AppBar(title: Text(l10n.importStudents)),
        body: SafeArea(
          child: Form(
            key: _form,
            child: CustomScrollView(
              slivers: [
                SliverPadding(
                  padding: const EdgeInsets.all(16),
                  sliver: SliverList.list(
                    children: [
                      Text(l10n.importHint),
                      const SizedBox(height: 16),
                      OutlinedButton.icon(
                        onPressed: _running ? null : _pick,
                        icon: const Icon(Icons.upload_file),
                        label: Text(l10n.chooseFile),
                      ),
                      if (_problem case final problem?)
                        Padding(
                          padding: const EdgeInsets.only(top: 16),
                          child: StatusText(problem),
                        ),
                      if (rows != null) ...[
                        const SizedBox(height: 16),
                        Text(l10n.importReady(good.length)),
                        if (bad.isNotEmpty) Text(l10n.importBad(bad.length)),
                        const SizedBox(height: 16),
                        IgnorePointer(
                          ignoring: _running || _sent > 0,
                          child: SubjectPicker(
                            subjects: loadedOrEmpty(
                              ref.watch(subjectsProvider),
                            ),
                            emptyLabel: l10n.subjectLater,
                            onChanged: (v) => _into = v,
                          ),
                        ),
                        const SizedBox(height: 16),
                        if (_sent > 0 || _running) ...[
                          LinearProgressIndicator(value: _sent / good.length),
                          const SizedBox(height: 8),
                          Text(l10n.importProgress(_sent, good.length)),
                        ],
                        if (failure != null)
                          StatusText(failureMessage(l10n, failure)),
                        if (finished && _sent > 0) ...[
                          Text(l10n.importAdded(_added)),
                          if (_existing > 0)
                            Text(l10n.importExisting(_existing)),
                          Text(l10n.importCardsHint),
                        ] else if (good.isNotEmpty)
                          FilledButton(
                            onPressed: _running ? null : _send,
                            child: Text(
                              failure == null
                                  ? l10n.importStart(good.length)
                                  : l10n.retry,
                            ),
                          ),
                      ],
                      if (lines.isNotEmpty) SectionTitle(l10n.importBadTitle),
                    ],
                  ),
                ),
                SliverList.builder(
                  itemCount: lines.length,
                  itemBuilder: (context, i) => ListTile(
                    title: Text(l10n.importLine(lines[i])),
                    subtitle: Text(_problemText(l10n, bad[lines[i]]!)),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A problem in words, read out by screen readers.
class StatusText extends StatelessWidget {
  const new(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: Text(
      text,
      style: TextStyle(color: Theme.of(context).colorScheme.error),
    ),
  );
}
