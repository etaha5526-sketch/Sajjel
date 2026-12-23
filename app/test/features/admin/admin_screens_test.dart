import 'package:centers_app/core/error/failure.dart';
import 'package:centers_app/core/error/failure_message.dart';
import 'package:centers_app/core/money/percent.dart';
import 'package:centers_app/core/security/lock_store.dart';
import 'package:centers_app/features/admin/admin_router.dart';
import 'package:centers_app/features/admin/presentation/admin_providers.dart';
import 'package:centers_app/features/admin/presentation/audit_screen.dart';
import 'package:centers_app/features/admin/presentation/center_screen.dart';
import 'package:centers_app/features/auth/domain/app_role.dart';
import 'package:centers_app/features/billing/presentation/invoice_view.dart';
import 'package:centers_app/features/teachers/presentation/teacher_providers.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_admin_repository.dart';
import '../../support/fake_auth_repository.dart';
import '../../support/pump_app.dart';

Future<AppLocalizations> _open(
  WidgetTester tester,
  FakeAdminRepository admin, {
  String? route,
  double textScale = 1,
}) async {
  final l10n = await pumpApp(
    tester,
    FakeAuthRepository(signedIn(AppRole.platformAdmin, aal2: true)),
    adminRouterProvider,
    textScale: textScale,
    overrides: [
      adminRepositoryProvider.overrideWithValue(admin),
      initialLockRecordProvider.overrideWithValue(
        LockRecord(userId: 'u-1', lastActive: DateTime.now(), biometric: false),
      ),
    ],
  );
  if (route != null) {
    final context = tester.element(find.byType(Scaffold).first);
    ProviderScope.containerOf(context).read(adminRouterProvider).go(route);
    await tester.pumpAndSettle();
  }
  return l10n;
}

Finder _field(String label) => find.widgetWithText(TextFormField, label);

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tapOn(tester, finder);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('billing: a payment is recorded once and can be taken back', (
    tester,
  ) async {
    final admin = FakeAdminRepository();
    final l10n = await _open(tester, admin, route: AdminRoutes.invoice('i1'));
    expect(find.text(l10n.invoiceTitle(7)), findsOneWidget);
    expect(find.text(l10n.invoiceOverdue), findsOneWidget);
    await _tap(tester, find.byType(FloatingActionButton));
    // More than what is left is refused before it is sent.
    await tester.enterText(_field(l10n.amountLabel), '5516');
    await _tap(tester, find.widgetWithText(FilledButton, l10n.recordPayment));
    expect(admin.calls, isEmpty);
    await tester.enterText(_field(l10n.amountLabel), '5515');
    admin.failNext = const NetworkFailure();
    await _tap(tester, find.widgetWithText(FilledButton, l10n.recordPayment));
    expect(admin.calls, isEmpty);
    await _tap(tester, find.widgetWithText(FilledButton, l10n.recordPayment));
    expect(admin.calls, ['pay:i1:551500:bank:']);
    expect(find.text(l10n.invoicePaid), findsOneWidget);
    expect(find.byType(FloatingActionButton), findsNothing);

    await tester.scrollUntilVisible(find.byTooltip(l10n.undoPayment), 200);
    await _tap(tester, find.byTooltip(l10n.undoPayment));
    await tester.enterText(_field(l10n.reasonLabel), 'تحويل غلط');
    await _tap(tester, find.widgetWithText(FilledButton, l10n.undoPayment));
    expect(admin.calls.last, 'undoPay:pay1:تحويل غلط');
    expect(find.byTooltip(l10n.undoPayment), findsNothing);
  });

  testWidgets('billing: the dates are set in one form', (tester) async {
    final admin = FakeAdminRepository();
    final l10n = await _open(tester, admin, route: AdminRoutes.billing);
    final line = find.text(l10n.billingTermsLine(5, 10, 14));
    await tester.scrollUntilVisible(line, 200);
    await _tap(tester, line);
    await tester.enterText(_field(l10n.issueDayLabel), '29');
    await _tap(tester, find.text(l10n.save));
    expect(find.text(l10n.numberRule(1, 28)), findsOneWidget);
    expect(admin.calls, isEmpty);
    await tester.enterText(_field(l10n.issueDayLabel), '٣');
    await tester.enterText(_field(l10n.graceDaysLabel), '0');
    await _tap(tester, find.text(l10n.save));
    expect(admin.calls, ['terms:3:10:0']);
  });

  testWidgets('billing: more time for one invoice, with a reason', (
    tester,
  ) async {
    final admin = FakeAdminRepository();
    final l10n = await _open(tester, admin, route: AdminRoutes.invoice('i1'));
    final more = find.text(l10n.extendInvoice);
    await tester.scrollUntilVisible(more, 200);
    await _tap(tester, more);
    final save = find.widgetWithText(FilledButton, l10n.extendInvoice);
    await _tap(tester, save);
    expect(find.text(l10n.reasonRule), findsOneWidget);
    expect(admin.calls, isEmpty);
    await tester.enterText(_field(l10n.reasonLabel), 'اتفقنا');
    await _tap(tester, save);
    expect(admin.calls, ['extend:i1:${centerToday()}:اتفقنا']);
  });

  testWidgets('each center tells its bill from outside', (tester) async {
    for (final scale in [1.0, 2.0]) {
      final l10n = await _open(
        tester,
        FakeAdminRepository(),
        route: AdminRoutes.centers,
        textScale: scale,
      );
      expect(find.text(l10n.billingFree), findsOneWidget);
      if (scale == 1) {
        final since = l10n.billingSince(l10n.monthName('2026-09-01'), 'أساسية');
        expect(find.text(since), findsWidgets);
        expect(find.textContaining('5,515.00'), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('billing: revenue, late centers, usage and invoice filters', (
    tester,
  ) async {
    final admin = FakeAdminRepository();
    final l10n = await _open(tester, admin, route: AdminRoutes.billing);
    expect(find.text(l10n.revenueOverdue), findsOneWidget);
    await tester.scrollUntilVisible(find.text('سنتر النور'), 200);
    expect(find.text('سنتر النور'), findsOneWidget);

    await _tap(tester, find.text(l10n.centersUsage));
    expect(find.textContaining(l10n.notBilledYet), findsOneWidget);
    expect(find.textContaining(l10n.noPlan), findsOneWidget);
    final before = admin.calls.length;
    await _tap(tester, find.byTooltip(l10n.previousMonth));
    expect(admin.calls.length, before + 1);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(find.text(l10n.invoicesTitle), -200);
    await _tap(tester, find.text(l10n.invoicesTitle));
    await _tap(tester, find.widgetWithText(ChoiceChip, l10n.invoiceOverdue));
    expect(admin.calls.last, 'invoices:overdue:null:null');
    await _tap(tester, find.textContaining('سنتر النور'));
    expect(find.text(l10n.invoiceTitle(7)), findsOneWidget);
  });

  testWidgets('WhatsApp: approving a text and switching the service on', (
    tester,
  ) async {
    final admin = FakeAdminRepository();
    final l10n = await _open(tester, admin, route: AdminRoutes.whatsapp);
    expect(find.text(l10n.adminWhatsappNotLinked), findsOneWidget);
    await tester.scrollUntilVisible(find.text(l10n.templateApproved), 200);
    await _tap(tester, find.text(l10n.templateApproved));
    await _tap(
      tester,
      find.widgetWithText(FilledButton, l10n.templateApproved),
    );
    expect(admin.calls.last, 'template:t1:true');
    await tester.drag(find.byType(ListView), const Offset(0, 2000));
    await tester.pumpAndSettle();

    await _tap(tester, find.text(l10n.adminWhatsappSwitch));
    expect(find.text(l10n.adminWhatsappStartBody), findsOneWidget);
    await _tap(tester, find.text(l10n.cancel));
    expect(admin.whatsappOn, isFalse);
    await _tap(tester, find.text(l10n.adminWhatsappSwitch));
    await _tap(
      tester,
      find.widgetWithText(FilledButton, l10n.adminWhatsappStart),
    );
    expect(admin.calls.last, 'whatsapp:true:null');
  });

  testWidgets('WhatsApp for one center', (tester) async {
    final admin = FakeAdminRepository();
    final l10n = await _open(tester, admin, route: AdminRoutes.center('c1'));
    await _tap(
      tester,
      find.widgetWithText(SwitchListTile, l10n.centerWhatsapp),
    );
    await _tap(tester, find.widgetWithText(FilledButton, l10n.continueAction));
    expect(admin.calls.last, 'whatsapp:true:c1');
  });

  testWidgets('what the nightly jobs found', (tester) async {
    final admin = FakeAdminRepository()
      ..problemRows = [
        {
          'at': '2026-12-22T02:00:00Z',
          'job': 'reconcile',
          'center_name': 'سنتر النور',
          'detail': 'day 2026-12-20: rollup differs',
        },
      ];
    final l10n = await _open(tester, admin, route: AdminRoutes.problems);
    expect(find.textContaining('rollup differs'), findsOneWidget);
    expect(find.text(l10n.noJobProblems), findsNothing);
  });

  testWidgets('dashboard shows the numbers and retries after a failure', (
    tester,
  ) async {
    final admin = FakeAdminRepository()..failNext = const NetworkFailure();
    final l10n = await _open(tester, admin);
    expect(find.text(failureMessage(l10n, const NetworkFailure())), findsOne);
    await _tap(tester, find.text(l10n.retry));
    expect(find.text('1234'), findsOneWidget);
    expect(find.text(l10n.statSuspendedCenters), findsOneWidget);
  });

  testWidgets('create a center: validation, server refusal, login shown once', (
    tester,
  ) async {
    final admin = FakeAdminRepository();
    final l10n = await _open(tester, admin, route: AdminRoutes.centers);
    await _tap(tester, find.text(l10n.createCenter));
    admin.calls.clear();
    final submit = find.widgetWithText(FilledButton, l10n.createCenter);

    await _tap(tester, submit);
    expect(find.text(l10n.nameTooShort), findsNWidgets(2));
    expect(admin.calls, isEmpty);

    await tester.enterText(_field(l10n.centerNameLabel), 'سنتر النور');
    await tester.enterText(_field(l10n.ownerNameLabel), 'صاحب النور');
    await tester.enterText(_field(l10n.ownerUsernameLabel), 'Nour.Owner');
    await tester.enterText(_field(l10n.centerCodeOptional), 'x!');
    await _tap(tester, submit);
    expect(find.text(l10n.centerCodeRule), findsOneWidget);

    await tester.enterText(_field(l10n.centerCodeOptional), 'nour1');
    admin.failNext = const ConflictFailure();
    await _tap(tester, submit);
    expect(find.text(failureMessage(l10n, const ConflictFailure())), findsOne);

    await _tap(tester, submit);
    expect(admin.calls, ['create:سنتر النور:صاحب النور:nour.owner:nour1']);
    expect(find.text('temp-pass-9'), findsOneWidget);
    await _tap(tester, find.text(l10n.credentialsSaved));
    expect(find.text('temp-pass-9'), findsNothing);
    expect(find.byType(CenterScreen), findsOneWidget);
  });

  testWidgets('suspending asks first, then shows the new state', (
    tester,
  ) async {
    final admin = FakeAdminRepository();
    final l10n = await _open(tester, admin, route: AdminRoutes.center('c1'));
    final button = find.widgetWithText(OutlinedButton, l10n.suspendCenter);

    await tester.scrollUntilVisible(button, 200);
    await _tap(tester, button);
    expect(find.text(l10n.suspendCenterBody('سنتر النور')), findsOneWidget);
    await _tap(tester, find.text(l10n.cancel));
    expect(admin.calls, isEmpty);

    await _tap(tester, button);
    await _tap(tester, find.widgetWithText(FilledButton, l10n.suspendCenter));
    expect(admin.calls, ['suspend:c1:true']);
    expect(find.text(l10n.reactivateCenter), findsOneWidget);
  });

  testWidgets('owner password reset shows the temporary password', (
    tester,
  ) async {
    final admin = FakeAdminRepository();
    final l10n = await _open(tester, admin, route: AdminRoutes.center('c1'));
    final menu = find.byTooltip(l10n.accountActions('صاحب النور'));
    await tester.scrollUntilVisible(menu, 200);
    await _tap(tester, menu);
    await _tap(tester, find.text(l10n.resetPassword));
    await _tap(tester, find.widgetWithText(FilledButton, l10n.resetPassword));
    expect(admin.calls, ['reset:owner-1']);
    expect(find.text('temp-pass-7'), findsOneWidget);
  });

  testWidgets('set a plan with a discount', (tester) async {
    final admin = FakeAdminRepository();
    final l10n = await _open(tester, admin, route: AdminRoutes.center('c1'));
    await _tap(tester, find.text(l10n.noPlan));
    expect(find.text(l10n.fromNextMonth), findsOneWidget);
    await _tap(tester, find.text('أساسية'));
    await tester.enterText(find.byType(TextField), '101');
    await tester.pump();
    expect(find.text(l10n.discountRule), findsOneWidget);
    await _tap(tester, find.text(l10n.save));
    expect(admin.calls, isEmpty);
    await tester.enterText(find.byType(TextField), '12.5');
    await tester.pump();
    await _tap(tester, find.text(l10n.save));
    expect(admin.calls, ['plan:c1:p1:1250']);
  });

  testWidgets('new plan with a discount tier', (tester) async {
    final admin = FakeAdminRepository()..planList = [];
    final l10n = await _open(tester, admin, route: AdminRoutes.plans);
    expect(find.text(l10n.noPlansYet), findsOneWidget);
    await _tap(tester, find.text(l10n.newPlan));
    await tester.enterText(_field(l10n.planNameLabel), 'أساسية');
    await tester.enterText(_field(l10n.tierBasePrice), '10');
    await _tap(tester, find.text(l10n.addTier));
    await tester.enterText(_field(l10n.tierAboveLabel), '0');
    await tester.enterText(_field(l10n.tierPrice), '7.50');
    await _tap(tester, find.text(l10n.save));
    expect(find.text(l10n.tierAboveRule), findsOneWidget);
    await tester.enterText(_field(l10n.tierAboveLabel), '1000');
    await _tap(tester, find.text(l10n.save));
    expect(admin.calls, ['savePlan:null:أساسية:0=1000,1000=750:0:0']);
  });

  testWidgets('centers load page after page and search starts over', (
    tester,
  ) async {
    final admin = FakeAdminRepository()..centerCount = 31;
    final l10n = await _open(tester, admin, route: AdminRoutes.centers);
    expect(admin.calls, ['centers::null']);
    await tester.scrollUntilVisible(
      find.text('سنتر 30'),
      400,
      scrollable: find.byType(Scrollable).last,
    );
    expect(admin.calls, ['centers::null', 'centers::29']);
    await tester.enterText(
      find.widgetWithText(TextField, l10n.searchCenters),
      'نور',
    );
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
    expect(admin.calls.last, 'centers:نور:null');
  });

  testWidgets('student details and the security log filter', (tester) async {
    final admin = FakeAdminRepository();
    final l10n = await _open(
      tester,
      admin,
      route: AdminRoutes.students('c1'),
      textScale: 1.6,
    );
    await _tap(tester, find.text('طالب تجريبي'));
    expect(find.text('1000000001'), findsOneWidget);
    await tester.scrollUntilVisible(find.text(l10n.examMissed), 300);
    expect(tester.takeException(), isNull);

    final context = tester.element(find.byType(Scaffold).last);
    ProviderScope.containerOf(context)
        .read(adminRouterProvider)
        .go(AdminRoutes.centerAudit('c1'));
    await tester.pumpAndSettle();
    expect(find.text(l10n.auditCenterCreate), findsOneWidget);
    await _tap(tester, find.byType(Switch));
    expect(admin.calls, ['audit:false:c1', 'audit:true:c1']);
  });

  testWidgets('teacher can be disabled after a confirmation', (tester) async {
    final admin = FakeAdminRepository();
    final l10n = await _open(tester, admin, route: AdminRoutes.teachers);
    expect(find.text('سنتر النور'), findsOneWidget);
    await _tap(tester, find.byTooltip(l10n.accountActions('مدرس تجريبي')));
    await _tap(tester, find.text(l10n.disableAccount));
    await _tap(tester, find.widgetWithText(FilledButton, l10n.disableAccount));
    expect(admin.calls, ['disable:t1:true']);
  });

  test('percent text round trip', () {
    for (final (bp, text) in [
      (0, '0'),
      (1250, '12.5'),
      (1205, '12.05'),
      (10000, '100'),
    ]) {
      expect(percentText(bp), text);
      expect(parsePercent(text), bp);
    }
    for (final bad in ['100.01', '-1', '1.234', 'x', '1.']) {
      expect(parsePercent(bad), isNull, reason: bad);
    }
  });

  test('an unknown audit action shows its code', () async {
    final l10n = await AppLocalizations.delegate.load(const Locale('ar'));
    expect(auditActionLabel(l10n, 'x.y'), 'x.y');
  });

  testWidgets('deletion requests are carried out after a warning', (
    tester,
  ) async {
    final admin = FakeAdminRepository()
      ..deletionRows = [
        {
          'user_id': 'u9',
          'requested_at': '2026-12-01T09:00:00Z',
          'kind': 'center_owner',
          'name': 'Mona',
          'centers': 'Noor',
        },
      ];
    final l10n = await _open(tester, admin, route: AdminRoutes.deletions);
    expect(find.textContaining(l10n.roleCenterOwner), findsOneWidget);
    admin.failNext = const ConflictFailure();
    await _tap(tester, find.text(l10n.deletionFinish));
    await _tap(tester, find.text(l10n.deletionFinish).last);
    expect(find.text(l10n.deletionCenterOpen), findsOneWidget);
    await _tap(tester, find.text(l10n.deletionFinish));
    await _tap(tester, find.text(l10n.deletionFinish).last);
    expect(admin.calls.last, 'finishDeletion:u9');
    expect(find.text(l10n.noDeletionRequests), findsOneWidget);
  });
}
