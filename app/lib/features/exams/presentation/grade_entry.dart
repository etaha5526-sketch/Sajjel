import 'package:centers_app/core/scan_feedback.dart';
import 'package:centers_app/core/widgets/form_dialog.dart';
import 'package:centers_app/features/exams/domain/exam_models.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:material_ui/material_ui.dart';

/// Fast entry: number, next, grade, done, and the cursor is back on the
/// number for the next paper.
class GradeEntryBar extends StatefulWidget {
  const new({
    required this.maxScore,
    required this.find,
    required this.onGrade,
    required this.onScan,
    super.key,
  });

  final num maxScore;

  /// The student with this number, if he belongs to the exam.
  final GradeRow? Function(int number) find;

  /// A null score: he did not sit it. False when it was not entered.
  final Future<bool> Function(GradeRow student, num? score) onGrade;
  final VoidCallback onScan;

  @override
  State<GradeEntryBar> createState() => _GradeEntryBarState();
}

class _GradeEntryBarState extends State<GradeEntryBar> {
  final _number = TextEditingController();
  final _score = TextEditingController();
  final _numberFocus = FocusNode();
  final _scoreFocus = FocusNode();
  String? _numberError;
  String? _scoreError;
  String? _last;

  @override
  void dispose() {
    _number.dispose();
    _score.dispose();
    _numberFocus.dispose();
    _scoreFocus.dispose();
    super.dispose();
  }

  GradeRow? get _student {
    final number = int.tryParse(_number.text.trim());
    return number == null ? null : widget.find(number);
  }

  void _numberDone() {
    if (_student == null) {
      ScanFeedback.bad();
      setState(() {
        _numberError = AppLocalizations.of(context).examNumberUnknown;
      });
      _numberFocus.requestFocus();
    } else {
      _scoreFocus.requestFocus();
    }
  }

  Future<void> _enter({bool absent = false}) async {
    final l10n = AppLocalizations.of(context);
    final student = _student;
    if (student == null) return _numberDone();
    final score = parseScore(_score.text, widget.maxScore);
    if (!absent && score == null) {
      ScanFeedback.bad();
      setState(() {
        _scoreError = l10n.scoreRule(scoreText(widget.maxScore));
      });
      _scoreFocus.requestFocus();
      return;
    }
    final value = absent ? null : score;
    if (!await widget.onGrade(student, value) || !mounted) return;
    setState(() {
      _last =
          '${student.name}: '
          '${value == null ? l10n.didNotSit : scoreText(value)}';
      _number.clear();
      _score.clear();
      _numberError = _scoreError = null;
    });
    _numberFocus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final student = _student;
    const keyboard = TextInputType.numberWithOptions(decimal: true);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 8,
            children: [
              Expanded(
                child: TextField(
                  controller: _number,
                  focusNode: _numberFocus,
                  keyboardType: TextInputType.number,
                  textInputAction: TextInputAction.next,
                  inputFormatters: const [WesternDigits()],
                  textDirection: TextDirection.ltr,
                  decoration: InputDecoration(
                    labelText: l10n.studentNumberLabel,
                    errorText: _numberError,
                    errorMaxLines: 3,
                  ),
                  onChanged: (_) => setState(() => _numberError = null),
                  onEditingComplete: _numberDone,
                ),
              ),
              Expanded(
                child: TextField(
                  controller: _score,
                  focusNode: _scoreFocus,
                  keyboardType: keyboard,
                  textInputAction: TextInputAction.done,
                  inputFormatters: const [WesternDigits()],
                  textDirection: TextDirection.ltr,
                  decoration: InputDecoration(
                    labelText: l10n.scoreLabel,
                    helperText: l10n.outOf(scoreText(widget.maxScore)),
                    errorText: _scoreError,
                    errorMaxLines: 3,
                  ),
                  onChanged: (_) => setState(() => _scoreError = null),
                  onEditingComplete: _enter,
                ),
              ),
            ],
          ),
          Semantics(
            liveRegion: true,
            child: Text(
              student == null
                  ? _last ?? ''
                  : [
                      student.name,
                      if (student.entered)
                        l10n.alreadyScored(
                          student.score == null
                              ? l10n.didNotSit
                              : scoreText(student.score!),
                        ),
                    ].join(' · '),
              style: theme.textTheme.titleMedium,
            ),
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton(
                onPressed: student == null ? null : _enter,
                child: Text(l10n.recordGrade),
              ),
              OutlinedButton(
                onPressed: student == null ? null : () => _enter(absent: true),
                child: Text(l10n.didNotSit),
              ),
              OutlinedButton.icon(
                onPressed: widget.onScan,
                icon: const Icon(Icons.qr_code_scanner),
                label: Text(l10n.scanGrades),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
