import 'package:centers_app/core/config/app_branding.dart';
import 'package:centers_app/core/export/table_export.dart';
import 'package:centers_app/core/money/percent.dart';
import 'package:centers_app/core/time/center_time.dart';
import 'package:centers_app/core/widgets/actions.dart';
import 'package:centers_app/features/billing/domain/billing_models.dart';
import 'package:centers_app/features/payments/domain/payment_repository.dart';
import 'package:centers_app/features/payments/presentation/payment_providers.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:material_ui/material_ui.dart';

/// Used by the owner's app and by the admin's.
extension BillingText on AppLocalizations {
  String monthName(String month) =>
      DateFormat.yMMMM(localeName).format(DateTime.parse(month));

  String invoiceState(InvoiceState s) => switch (s) {
    InvoiceState.issued => invoiceIssued,
    InvoiceState.overdue => invoiceOverdue,
    InvoiceState.paid => invoicePaid,
  };
}

/// Icon and word, never color alone.
class InvoiceMark extends StatelessWidget {
  const new(this.state, {super.key});

  final InvoiceState state;

  @override
  Widget build(BuildContext context) {
    final text = AppLocalizations.of(context).invoiceState(state);
    if (state == InvoiceState.overdue) return StatusMark(text);
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 4,
      children: [
        Icon(
          state == InvoiceState.paid ? Icons.check_circle : Icons.schedule,
          size: 16,
        ),
        Text(text),
      ],
    );
  }
}

/// How the amount came about: label and value.
List<(String, String)> billLines(AppLocalizations l10n, Bill b) => [
  for (final t in b.tiers)
    if (t.count > 0 || t.above == 0)
      (
        l10n.billTier(t.count, l10n.money(t.unit)),
        l10n.money(t.unit.times(t.count)),
      ),
  if (b.discountBp > 0)
    (l10n.discountLine(percentText(b.discountBp)), l10n.money(b.discount)),
  if (b.whatsappCount > 0)
    (l10n.billMessages(b.whatsappCount), l10n.money(b.whatsapp)),
  if (!b.aiCalls.isZero) (l10n.billCalls, l10n.money(b.aiCalls)),
  (l10n.billTotal, l10n.money(b.total)),
];

/// The invoice as a file: the same lines as on the screen.
ExportTable invoiceTable(AppLocalizations l10n, Invoice i) => (
  title: [
    AppBranding.nameFor(l10n.localeName),
    l10n.invoiceTitle(i.number),
  ].join(' · '),
  subtitle: [
    '${i.center} (${i.code})',
    l10n.invoiceMonth(l10n.monthName(i.month)),
    l10n.invoiceDates(
      CenterTime().date(i.issuedAt, l10n.localeName),
      l10n.day(i.dueOn),
    ),
    '${l10n.planLine(i.bill.plan)} · ${l10n.invoiceState(i.state)}',
  ].join('\n'),
  headers: [l10n.columnItem, l10n.columnValue],
  rows: [
    for (final (label, value) in billLines(l10n, i.bill)) [label, value],
    [l10n.invoicePaidAmount, l10n.money(i.paid)],
    [l10n.invoiceLeft, l10n.money(i.left)],
    for (final s in i.subjects) [_subject(s), l10n.billSubscriptions(s.count)],
  ],
);

String _subject(({String name, String? grade, int count}) s) =>
    [s.name, ?s.grade].join(' · ');

/// The receipt of one payment, on the paper the center's receipts use.
ReceiptPaper invoiceReceipt(
  AppLocalizations l10n,
  Invoice i,
  InvoicePayment p,
) => (
  center: AppBranding.nameFor(l10n.localeName),
  title: l10n.receiptTitle,
  head: [
    (l10n.receiptSearch, '${p.receipt}'),
    (l10n.centerTitle, '${i.center} (${i.code})'),
    (l10n.receiptDate, CenterTime().date(p.at, l10n.localeName)),
    (l10n.receiptMethod, l10n.method(p.method)),
  ],
  blocks: [
    (
      title: l10n.invoiceTitle(i.number),
      lines: [
        (l10n.invoiceMonthLabel, l10n.monthName(i.month)),
        (l10n.billTotal, l10n.money(i.bill.total)),
        if (p.undone) (l10n.paymentUndone, ''),
      ],
    ),
  ],
  total: (l10n.receiptPaid, l10n.money(p.amount)),
);

/// Everything about one invoice. [undo] only for the admin.
List<Widget> invoiceBody(
  BuildContext context,
  WidgetRef ref,
  Invoice i, {
  void Function(InvoicePayment)? undo,
}) {
  final l10n = AppLocalizations.of(context);
  final time = CenterTime();
  Future<void> share(InvoicePayment p) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await ref
          .read(receiptOutputProvider)
          .send(invoiceReceipt(l10n, i, p), share: true);
    } on Object {
      messenger.showSnackBar(SnackBar(content: Text(l10n.exportFailed)));
    }
  }

  return [
    ListTile(
      title: Text(
        l10n.monthName(i.month),
        style: Theme.of(context).textTheme.headlineSmall,
      ),
      subtitle: Text('${i.center} · ${l10n.planLine(i.bill.plan)}'),
      trailing: InvoiceMark(i.state),
    ),
    InfoTile(l10n.invoiceIssuedOn, time.date(i.issuedAt, l10n.localeName)),
    InfoTile(l10n.invoiceDueOn, l10n.day(i.dueOn)),
    if (i.extension case final reason?)
      ListTile(
        leading: const Icon(Icons.update),
        title: Text(l10n.invoiceExtendedLine(l10n.day(i.firstDueOn), reason)),
      ),
    SectionTitle(l10n.billDetails),
    for (final (label, value) in billLines(l10n, i.bill))
      InfoTile(label, value),
    InfoTile(l10n.invoicePaidAmount, l10n.money(i.paid)),
    InfoTile(l10n.invoiceLeft, l10n.money(i.left)),
    if (i.payments.isNotEmpty) SectionTitle(l10n.invoicePayments),
    for (final p in i.payments)
      ListTile(
        leading: Icon(p.amount.isNegative ? Icons.undo : Icons.payments),
        title: Text(
          p.amount.isNegative
              ? l10n.paymentReversal(l10n.money(-p.amount))
              : l10n.money(p.amount),
        ),
        subtitle: Text(
          [
            '${time.date(p.at, l10n.localeName)} · ${l10n.method(p.method)}',
            l10n.receiptNumberLine('${p.receipt}'),
            ?p.note,
            if (p.undone) l10n.paymentUndone,
          ].join('\n'),
        ),
        trailing: p.amount.isNegative
            ? null
            : Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: l10n.shareReceipt,
                    icon: const Icon(Icons.receipt_long),
                    onPressed: () => share(p),
                  ),
                  if (undo != null && !p.undone)
                    IconButton(
                      tooltip: l10n.undoPayment,
                      icon: const Icon(Icons.undo),
                      onPressed: () => undo(p),
                    ),
                ],
              ),
      ),
    if (i.subjects.isNotEmpty) SectionTitle(l10n.billBySubject),
    for (final s in i.subjects)
      InfoTile(_subject(s), l10n.billSubscriptions(s.count)),
  ];
}

/// One line of a list of invoices.
class InvoiceTile extends StatelessWidget {
  const new({required this.row, required this.onTap, super.key});

  final InvoiceRow row;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final left = row.total - row.paid;
    return ListTile(
      title: Text([?row.center, l10n.monthName(row.month)].join(' · ')),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${l10n.invoiceTitle(row.number)} · '
            '${l10n.billSubscriptions(row.count)}',
          ),
          if (row.state != InvoiceState.paid)
            Text(l10n.invoiceLeftLine(l10n.money(left), l10n.day(row.dueOn))),
          InvoiceMark(row.state),
        ],
      ),
      trailing: Text(
        l10n.money(row.total),
        style: Theme.of(context).textTheme.titleMedium,
      ),
      onTap: onTap,
    );
  }
}

/// Amount and day, in one place for the home page and the bill page.
String dueText(AppLocalizations l10n, BillingDue d) => d.overdue
    ? l10n.billingOverdue(l10n.money(d.due), l10n.day(d.dueOn!))
    : l10n.billingUnpaid(l10n.money(d.due), l10n.day(d.dueOn!));

extension OwesMoney on BillingDue {
  bool get owes => !due.isZero && dueOn != null;
}
