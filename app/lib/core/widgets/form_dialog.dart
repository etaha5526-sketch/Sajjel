import 'package:centers_app/core/error/failure.dart';
import 'package:centers_app/core/error/failure_message.dart';
import 'package:centers_app/core/money/money.dart';
import 'package:centers_app/core/money/percent.dart';
import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// A small form in a dialog. It stays open and says why when saving fails.
/// Returns the saved value, or null when cancelled. [conflict] explains a
/// refusal the general message would not.
Future<Ok<T>?> showFormDialog<T>(
  BuildContext context, {
  required String title,
  required List<Widget> Function(StateSetter update) fields,
  required Future<Result<T>> Function() save,
  String? action,
  String? conflict,
}) => showDialog<Ok<T>>(
  context: context,
  barrierDismissible: false,
  builder: (_) => _FormDialog<T>(
    title: title,
    fields: fields,
    save: save,
    action: action,
    conflict: conflict,
  ),
);

class _FormDialog<T> extends StatefulWidget {
  const new({
    required this.title,
    required this.fields,
    required this.save,
    this.action,
    this.conflict,
  });

  final String title;
  final List<Widget> Function(StateSetter update) fields;
  final Future<Result<T>> Function() save;
  final String? action;
  final String? conflict;

  @override
  State<_FormDialog<T>> createState() => _FormDialogState<T>();
}

class _FormDialogState<T> extends State<_FormDialog<T>> {
  final _form = GlobalKey<FormState>();
  bool _busy = false;
  Failure? _failure;

  Future<void> _save() async {
    if (_busy || !_form.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _failure = null;
    });
    final result = await widget.save();
    if (!mounted) return;
    switch (result) {
      case Ok():
        Navigator.pop(context, result);
      case Err(:final failure):
        setState(() {
          _busy = false;
          _failure = failure;
        });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final failure = _failure;
    return PopScope(
      canPop: !_busy,
      child: AlertDialog(
        title: Text(widget.title),
        scrollable: true,
        content: Form(
          key: _form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 12,
            children: [
              ...widget.fields(setState),
              if (failure != null)
                Semantics(
                  liveRegion: true,
                  child: Text(
                    failure is ConflictFailure && widget.conflict != null
                        ? widget.conflict!
                        : failureMessage(l10n, failure),
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: _busy ? null : () => Navigator.pop(context),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            onPressed: _busy ? null : _save,
            child: Text(widget.action ?? l10n.save),
          ),
        ],
      ),
    );
  }
}

/// Arabic keyboards type ٠–٩ and ٫; the app and the server use 0–9 and a dot.
class WesternDigits extends TextInputFormatter {
  const new();

  static const _eastern = '٠١٢٣٤٥٦٧٨٩';

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) => newValue.copyWith(
    text: newValue.text
        .replaceAllMapped(
          RegExp('[$_eastern]'),
          (m) => '${_eastern.indexOf(m[0]!)}',
        )
        .replaceAll('٫', '.'),
  );
}

/// Text input that reports each change; [numeric] for amounts and counts.
class FormInput extends StatelessWidget {
  const new({
    required this.label,
    required this.onChanged,
    this.initial = '',
    this.validator,
    this.numeric = false,
    this.ltr = false,
    this.helper,
    this.autofocus = false,
    this.lines = 1,
    super.key,
  });

  final String label;
  final String initial;
  final ValueChanged<String> onChanged;
  final FormFieldValidator<String>? validator;
  final bool numeric;
  final bool ltr;
  final String? helper;
  final bool autofocus;

  /// More than one for longer texts.
  final int lines;

  @override
  Widget build(BuildContext context) => TextFormField(
    initialValue: initial,
    onChanged: onChanged,
    validator: validator,
    keyboardType: numeric
        ? const TextInputType.numberWithOptions(decimal: true)
        : null,
    inputFormatters: numeric ? const [WesternDigits()] : null,
    textDirection: ltr || numeric ? TextDirection.ltr : null,
    textInputAction: lines > 1 ? TextInputAction.newline : TextInputAction.next,
    maxLines: lines,
    autofocus: autofocus,
    autocorrect: false,
    decoration: InputDecoration(
      labelText: label,
      helperText: helper,
      helperMaxLines: 3,
    ),
  );
}

/// Convenience checks; the server decides.
abstract final class FormRules {
  static FormFieldValidator<String> length(
    AppLocalizations l10n, {
    int min = 2,
  }) =>
      (v) => (v ?? '').trim().length < min
      ? (min == 1 ? l10n.fieldRequired : l10n.nameTooShort)
      : null;

  static FormFieldValidator<String> price(AppLocalizations l10n) =>
      (v) => Money.tryParse(v ?? '') == null ? l10n.priceRule : null;

  static FormFieldValidator<String> number(
    AppLocalizations l10n,
    int min,
    int max,
  ) => (v) {
    final n = int.tryParse((v ?? '').trim());
    return n == null || n < min || n > max ? l10n.numberRule(min, max) : null;
  };

  /// An empty field passes when [optional].
  static FormFieldValidator<String> percent(
    AppLocalizations l10n, {
    bool optional = false,
  }) => (v) {
    final text = (v ?? '').trim();
    if (text.isEmpty) return optional ? null : l10n.discountRule;
    return parsePercent(text) == null ? l10n.discountRule : null;
  };
}
