import 'package:centers_app/core/money/money.dart';
import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/core/uuid.dart';
import 'package:centers_app/core/widgets/form_dialog.dart';
import 'package:centers_app/features/payments/domain/payment_models.dart';
import 'package:centers_app/features/payments/presentation/payment_providers.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

/// Cash first; the others with one tap.
class MethodInput extends StatelessWidget {
  const new({required this.value, required this.onChanged, super.key});

  final PaymentMethod value;
  final ValueChanged<PaymentMethod> onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 4,
      children: [
        Text(l10n.methodLabel, style: Theme.of(context).textTheme.bodySmall),
        Wrap(
          spacing: 8,
          children: [
            for (final m in PaymentMethod.values)
              ChoiceChip(
                label: Text(l10n.method(m)),
                selected: m == value,
                onSelected: (_) => onChanged(m),
              ),
          ],
        ),
      ],
    );
  }
}

/// An amount above zero and at most [max].
FormFieldValidator<String> amountRule(
  AppLocalizations l10n,
  Money max, {
  bool zero = false,
}) => (v) {
  final amount = Money.tryParse(v ?? '');
  if (amount == null) return l10n.priceRule;
  if (amount.isZero && !zero) return l10n.amountRule;
  return amount.piasters > max.piasters
      ? l10n.amountTooBig(l10n.money(max))
      : null;
};

/// Takes money for [subscription], or for everything he owes, oldest first.
/// True when it was paid.
Future<bool> collectMoney(
  BuildContext context,
  WidgetRef ref, {
  required String studentId,
  required String name,
  required Money due,
  Subscription? subscription,
}) async {
  final l10n = AppLocalizations.of(context);
  final repo = ref.read(paymentRepositoryProvider);
  // One id for the whole dialog: pressing again after a lost answer is safe.
  final request = newUuid();
  var amount = due.inputText;
  var method = PaymentMethod.cash;
  final paid = await showFormDialog<List<String>>(
    context,
    title: l10n.collectDues,
    action: l10n.collectPart,
    conflict: l10n.collectConflict,
    fields: (update) => [
      Text(
        subscription == null
            ? l10n.collectHint(name, l10n.money(due))
            : l10n.collectOneHint(name, l10n.money(due), subscription.title),
      ),
      FormInput(
        label: l10n.amountLabel,
        initial: amount,
        numeric: true,
        validator: amountRule(l10n, due),
        onChanged: (v) => amount = v,
      ),
      MethodInput(value: method, onChanged: (m) => update(() => method = m)),
    ],
    save: () => repo.collect(
      studentId,
      Money.tryParse(amount)!,
      method,
      requestId: request,
      subscriptionId: subscription?.id,
    ),
  );
  if (paid == null) return false;
  if (!context.mounted) return true;
  moneyChanged(ref);
  showPaid(context, l10n.collected(l10n.money(Money.tryParse(amount)!)), paid);
  return true;
}

/// Says it is done and offers the receipt.
void showPaid(BuildContext context, String text, Ok<List<String>> receipts) {
  final router = GoRouter.of(context);
  ScaffoldMessenger.of(context)
    ..removeCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(text),
        duration: const Duration(seconds: 8),
        persist: false,
        action: SnackBarAction(
          label: AppLocalizations.of(context).showReceipt,
          onPressed: () => router.push(PaymentRoutes.receipt(receipts.value)),
        ),
      ),
    );
}
