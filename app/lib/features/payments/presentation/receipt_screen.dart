import 'package:centers_app/core/money/money.dart';
import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/core/security/platform_security.dart';
import 'package:centers_app/core/uuid.dart';
import 'package:centers_app/core/widgets/data_page.dart';
import 'package:centers_app/core/widgets/form_dialog.dart';
import 'package:centers_app/features/centers/domain/center_models.dart';
import 'package:centers_app/features/centers/presentation/center_providers.dart';
import 'package:centers_app/features/payments/domain/payment_models.dart';
import 'package:centers_app/features/payments/presentation/collect_dialog.dart';
import 'package:centers_app/features/payments/presentation/payment_providers.dart';
import 'package:centers_app/features/payments/presentation/receipt_text.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

/// One or more receipts of one payment: read, print, send, void, refund.
class ReceiptScreen extends ConsumerWidget {
  const new({required this.ids, super.key});

  /// Joined with commas.
  final String ids;

  Future<void> _send(
    BuildContext context,
    WidgetRef ref,
    List<Receipt> receipts, {
    required bool share,
  }) async {
    final l10n = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await ref
          .read(receiptOutputProvider)
          .send(receiptPaper(l10n, receipts), share: share);
    } on Object {
      messenger.showSnackBar(SnackBar(content: Text(l10n.exportFailed)));
    }
  }

  Future<void> _reverse(
    BuildContext context,
    WidgetRef ref,
    Receipt r, {
    required bool refund,
  }) async {
    final l10n = AppLocalizations.of(context);
    final repo = ref.read(paymentRepositoryProvider);
    final request = newUuid();
    var reason = '';
    var amount = r.refundable.inputText;
    var method = r.method;
    final title = refund ? l10n.refundPayment : l10n.voidPayment;
    final done = await showFormDialog<String>(
      context,
      title: title,
      action: title,
      conflict: l10n.reverseConflict,
      fields: (update) => [
        Text(
          refund
              ? l10n.refundBody(r.student)
              : l10n.voidPaymentBody(l10n.money(r.amount), r.student),
        ),
        if (refund) ...[
          FormInput(
            label: l10n.amountLabel,
            initial: amount,
            numeric: true,
            validator: amountRule(l10n, r.refundable),
            onChanged: (v) => amount = v,
          ),
          MethodInput(
            value: method,
            onChanged: (m) => update(() => method = m),
          ),
        ],
        FormInput(
          label: l10n.reasonLabel,
          validator: (v) =>
              (v ?? '').trim().length < 3 ? l10n.reasonRule : null,
          onChanged: (v) => reason = v,
        ),
      ],
      save: () => refund
          ? repo.refund(
              r.id,
              Money.tryParse(amount)!,
              method,
              reason.trim(),
              requestId: request,
            )
          : repo.voidPayment(r.id, reason.trim(), requestId: request),
    );
    if (done == null || !context.mounted) return;
    moneyChanged(ref);
    showPaid(context, l10n.reversed, Ok([done.value]));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final canVoid = canDo(ref, StaffPermission.paymentsVoid);
    return SecureScreen(
      child: DataPage<List<Receipt>>(
        title: l10n.showReceipt,
        value: ref.watch(receiptProvider(ids)),
        onRefresh: () => ref.invalidate(receiptProvider(ids)),
        isEmpty: (all) => all.isEmpty,
        emptyMessage: l10n.noReceipts,
        builder: (context, all) {
          final paper = receiptPaper(l10n, all);
          final theme = Theme.of(context);
          Widget lines(List<(String, String)> list) => Column(
            children: [
              for (final (label, value) in list)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 12,
                    children: [
                      Flexible(child: Text(label)),
                      Flexible(
                        flex: 2,
                        child: Text(
                          value,
                          textAlign: TextAlign.end,
                          style: theme.textTheme.titleSmall,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          );
          return [
            Card(
              margin: const EdgeInsets.all(16),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      paper.center,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.titleLarge,
                    ),
                    Text(paper.title, textAlign: TextAlign.center),
                    const Divider(height: 24),
                    lines(paper.head),
                    for (final (i, b) in paper.blocks.indexed) ...[
                      const Divider(height: 24),
                      Text(b.title, style: theme.textTheme.titleMedium),
                      lines(b.lines),
                      if (canVoid && !all[i].refundable.isZero)
                        Wrap(
                          spacing: 8,
                          children: [
                            TextButton(
                              onPressed: () =>
                                  _reverse(context, ref, all[i], refund: true),
                              child: Text(l10n.refundPayment),
                            ),
                            if (all[i].returned.isZero)
                              TextButton(
                                onPressed: () => _reverse(
                                  context,
                                  ref,
                                  all[i],
                                  refund: false,
                                ),
                                child: Text(l10n.voidPayment),
                              ),
                          ],
                        ),
                    ],
                    if (paper.total case final total?) ...[
                      const Divider(height: 24),
                      lines([total]),
                    ],
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                spacing: 12,
                children: [
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: () => _send(context, ref, all, share: true),
                      icon: const Icon(Icons.share),
                      label: Text(l10n.shareReceipt),
                    ),
                  ),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () => _send(context, ref, all, share: false),
                      icon: const Icon(Icons.print),
                      label: Text(l10n.printReceipt),
                    ),
                  ),
                ],
              ),
            ),
          ];
        },
      ),
    );
  }
}
