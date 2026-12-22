import 'package:centers_app/core/money/money.dart';
import 'package:centers_app/core/time/center_time.dart';
import 'package:centers_app/features/payments/domain/payment_models.dart';
import 'package:centers_app/features/payments/domain/payment_repository.dart';
import 'package:centers_app/features/payments/presentation/payment_providers.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';

/// The same words on the screen and on paper. The receipts are of one student.
ReceiptPaper receiptPaper(AppLocalizations l10n, List<Receipt> receipts) {
  final first = receipts.first;
  final time = CenterTime();
  final total = receipts.fold(Money.zero, (sum, r) => sum + r.amount);
  return (
    center: first.center,
    title: switch (first.kind) {
      PaymentKind.payment => l10n.receiptTitle,
      PaymentKind.voided => l10n.receiptVoid,
      PaymentKind.refund => l10n.receiptRefund,
    },
    head: [
      (l10n.receiptStudent, first.student),
      (l10n.studentNumberLabel, '${first.studentNumber}'),
      (
        l10n.receiptDate,
        '${time.date(first.at, l10n.localeName)} '
            '${time.time(first.at, l10n.localeName)}',
      ),
      (l10n.receiptMethod, l10n.method(first.method)),
      if (first.collector case final name?) (l10n.receiptCollector, name),
    ],
    blocks: [
      for (final r in receipts)
        (
          title: r.title,
          lines: [
            (l10n.receiptSearch, r.number),
            if (r.cancelled) (l10n.receiptCancelledMark, ''),
            if (!r.cancelled && !r.returned.isZero)
              (l10n.receiptReturnedMark(l10n.money(r.returned)), ''),
            if (r.reverses case final number?) (l10n.receiptOf, number),
            if (r.subscriptionKind == SubscriptionKind.perSession)
              (l10n.paidThisSession, l10n.day(r.startsOn))
            else
              (
                l10n.receiptPeriod,
                l10n.periodRange(l10n.day(r.startsOn), l10n.day(r.endsOn)),
              ),
            if (r.subscriptionKind == SubscriptionKind.sessionBundle)
              (l10n.receiptSessions, '${r.sessionsTotal}'),
            (l10n.receiptPrice, l10n.money(r.price)),
            (
              r.kind == PaymentKind.payment
                  ? l10n.receiptPaid
                  : l10n.receiptReturned,
              l10n.money(r.amount.isNegative ? -r.amount : r.amount),
            ),
            if (r.kind != PaymentKind.refund && !r.left.isZero)
              (l10n.receiptLeft, l10n.money(r.left)),
            if (r.reason case final reason?) (l10n.receiptReason, reason),
          ],
        ),
    ],
    total: receipts.length > 1 ? (l10n.receiptTotal, l10n.money(total)) : null,
  );
}
