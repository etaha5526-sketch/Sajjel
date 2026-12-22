import 'package:centers_app/core/money/money.dart';
import 'package:centers_app/core/uuid.dart';
import 'package:centers_app/core/widgets/actions.dart';
import 'package:centers_app/core/widgets/form_dialog.dart';
import 'package:centers_app/features/cashbox/domain/cash_models.dart';
import 'package:centers_app/features/cashbox/presentation/cash_providers.dart';
import 'package:centers_app/features/payments/domain/payment_models.dart';
import 'package:centers_app/features/payments/presentation/collect_dialog.dart';
import 'package:centers_app/features/payments/presentation/payment_providers.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

/// Records an expense, an income, or cash moved in or out.
Future<void> addCashEntry(
  BuildContext context,
  WidgetRef ref,
  CashToday box,
  CashType type,
) async {
  final l10n = AppLocalizations.of(context);
  // One id for the whole dialog: pressing again after a lost answer is safe.
  final request = newUuid();
  var amount = '';
  var category = '';
  var note = '';
  var day = box.today;
  var method = PaymentMethod.cash;
  final kind = type == CashType.income ? CashKind.income : CashKind.expense;
  final known = box.categories[kind] ?? const [];
  final names = {
    ...known,
    if (type == CashType.expense)
      ...l10n.expenseExamples.split(RegExp('[،,]')).map((n) => n.trim()),
  }.take(12).toList();

  Future<void> pick(StateSetter update) async {
    final picked = await showDatePicker(
      context: context,
      firstDate: DateTime.parse(box.openFrom),
      lastDate: DateTime.parse(box.today),
      initialDate: DateTime.parse(day),
    );
    if (picked != null) {
      update(() => day = DateFormat('yyyy-MM-dd', 'en').format(picked));
    }
  }

  final saved = await showFormDialog<void>(
    context,
    title: l10n.cashType(type),
    action: l10n.recordEntry,
    conflict: l10n.cashEntryConflict,
    fields: (update) => [
      if (type.isTransfer)
        Text(type == CashType.putIn ? l10n.putInHint : l10n.takeOutHint),
      FormInput(
        label: l10n.amountLabel,
        numeric: true,
        autofocus: true,
        validator: amountRule(l10n, const Money.fromPounds(100000000)),
        onChanged: (v) => amount = v,
      ),
      if (!type.isTransfer) ...[
        _CategoryInput(names: names, onChanged: (v) => category = v),
        MethodInput(value: method, onChanged: (m) => update(() => method = m)),
      ],
      FormInput(
        label: l10n.payNoteLabel,
        validator: (v) =>
            (v ?? '').trim().length > 200 ? l10n.payNoteTooLong : null,
        onChanged: (v) => note = v,
      ),
      if (box.todayClosed)
        Text(l10n.cashTodayClosedNote)
      else if (box.openFrom != box.today)
        OutlinedButton.icon(
          onPressed: () => pick(update),
          icon: const Icon(Icons.event),
          label: Text(l10n.cashEntryDay(l10n.day(day))),
        ),
    ],
    save: () => ref
        .read(cashRepositoryProvider)
        .save(
          requestId: request,
          type: type,
          amount: Money.tryParse(amount)!,
          method: method,
          category: type.isTransfer ? null : category.trim(),
          note: note.trim().isEmpty ? null : note.trim(),
          day: day == box.today ? null : day,
        ),
  );
  if (!context.mounted) return;
  // After a refusal too: the day may have been closed meanwhile.
  moneyChanged(ref);
  if (saved == null) return;
  reportResult(
    context,
    saved,
    l10n.cashEntrySaved(l10n.money(Money.tryParse(amount)!)),
  );
}

/// The name of an expense or income, typed or picked from earlier ones.
class _CategoryInput extends StatefulWidget {
  const new({required this.names, required this.onChanged});

  final List<String> names;
  final ValueChanged<String> onChanged;

  @override
  State<_CategoryInput> createState() => _CategoryInputState();
}

class _CategoryInputState extends State<_CategoryInput> {
  final _text = TextEditingController();

  @override
  void initState() {
    super.initState();
    _text.addListener(() => widget.onChanged(_text.text));
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 8,
      children: [
        TextFormField(
          controller: _text,
          validator: (v) {
            final length = (v ?? '').trim().length;
            return length < 2 || length > 60 ? l10n.cashCategoryRule : null;
          },
          decoration: InputDecoration(labelText: l10n.cashCategoryLabel),
        ),
        Wrap(
          spacing: 8,
          children: [
            for (final name in widget.names)
              ActionChip(label: Text(name), onPressed: () => _text.text = name),
          ],
        ),
      ],
    );
  }
}
