import 'package:centers_app/app/public_router.dart';
import 'package:centers_app/core/export/table_export.dart';
import 'package:centers_app/core/money/money.dart';
import 'package:centers_app/features/auth/domain/app_role.dart';
import 'package:centers_app/features/billing/domain/billing_models.dart';
import 'package:centers_app/features/billing/presentation/invoice_view.dart';
import 'package:centers_app/features/payments/presentation/payment_providers.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_auth_repository.dart';
import '../../support/fake_billing.dart';
import '../../support/pump_app.dart';

Future<AppLocalizations> _home(
  WidgetTester tester,
  FakeBilling billing, {
  AppRole role = AppRole.centerOwner,
  double textScale = 1,
}) => pumpApp(
  tester,
  FakeAuthRepository(signedIn(role)),
  publicRouterProvider,
  billing: billing,
  textScale: textScale,
);

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tapOn(tester, finder);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('the owner sees his usage, invoices and what is left', (
    tester,
  ) async {
    final billing = FakeBilling()..dueJson = FakeBilling.owed(overdue: true);
    final l10n = await _home(tester, billing);
    final due = BillingDue.fromJson(billing.dueJson);
    expect(find.text(dueText(l10n, due)), findsOneWidget);

    await openMore(
      tester,
      l10n,
      group: l10n.groupCenter,
      place: l10n.billingTitle,
    );
    expect(billing.calls, contains('month'));
    expect(find.text(dueText(l10n, due)), findsOneWidget);
    expect(find.text('1200'), findsOneWidget);

    await _tap(tester, find.text(l10n.invoicesTitle));
    expect(find.text(l10n.invoicePaid), findsOneWidget);
    expect(find.text(l10n.invoiceOverdue), findsOneWidget);
    await _tap(tester, find.text(l10n.invoiceOverdue));
    expect(billing.calls.last, 'invoice i1');
    await tester.scrollUntilVisible(find.byTooltip(l10n.shareReceipt), 200);
    expect(find.byTooltip(l10n.undoPayment), findsNothing);
  });

  testWidgets('nothing to pay: no note at home; no plan is said plainly', (
    tester,
  ) async {
    final billing = FakeBilling()..hasPlan = false;
    final l10n = await _home(tester, billing, textScale: 2);
    expect(find.text(l10n.billingTitle), findsNothing);
    await openMore(
      tester,
      l10n,
      group: l10n.groupCenter,
      place: l10n.billingTitle,
    );
    await tester.scrollUntilVisible(find.text(l10n.billNoPlan), 200);
    expect(tester.takeException(), isNull);
  });

  testWidgets('staff neither see it nor ask for it', (tester) async {
    final billing = FakeBilling();
    final l10n = await _home(tester, billing, role: AppRole.centerStaff);
    await openMore(tester, l10n);
    expect(find.textContaining(l10n.billingTitle), findsNothing);
    expect(billing.calls, isEmpty);
  });

  test('the lines add up to the total, on screen and in the file', () async {
    final l10n = await AppLocalizations.delegate.load(const Locale('ar'));
    final invoice = Invoice.fromJson(invoiceJson());
    final bill = invoice.bill;
    final tiers = bill.tiers.fold(
      Money.zero,
      (sum, t) => sum + t.unit.times(t.count),
    );
    expect(tiers, bill.subscriptions);
    expect(tiers - bill.discount + bill.whatsapp + bill.aiCalls, bill.total);
    expect(invoice.left, const Money.fromPiasters(551500));

    final table = invoiceTable(l10n, invoice);
    final lines = billLines(l10n, bill);
    expect(lines.length, 5, reason: 'an unused tier is not listed');
    for (final (label, value) in lines) {
      expect(table.rows, contains(equals([label, value])));
    }
    TestWidgetsFlutterBinding.ensureInitialized();
    final pdf = await buildTablePdf(
      table,
      regular: await rootBundle.load(
        'assets/fonts/IBMPlexSansArabic-Regular.ttf',
      ),
      bold: await rootBundle.load('assets/fonts/IBMPlexSansArabic-Bold.ttf'),
    );
    expect(String.fromCharCodes(pdf.take(5)), '%PDF-');

    final receipt = invoiceReceipt(l10n, invoice, invoice.payments.single);
    expect(receipt.total, (l10n.receiptPaid, l10n.money(invoice.paid)));
  });
}
