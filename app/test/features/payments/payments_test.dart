import 'package:centers_app/app/public_router.dart';
import 'package:centers_app/core/error/failure.dart';
import 'package:centers_app/features/attendance/domain/attendance_models.dart';
import 'package:centers_app/features/attendance/presentation/attendance_providers.dart';
import 'package:centers_app/features/auth/domain/app_role.dart';
import 'package:centers_app/features/auth/domain/auth_repository.dart';
import 'package:centers_app/features/centers/domain/center_models.dart';
import 'package:centers_app/features/payments/presentation/payment_providers.dart';
import 'package:centers_app/features/students/presentation/student_providers.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_attendance.dart';
import '../../support/fake_auth_repository.dart';
import '../../support/fake_center.dart';
import '../../support/fake_payments.dart';
import '../../support/fake_students.dart';
import '../../support/pump_app.dart';

const Set<StaffPermission> _collect = {StaffPermission.paymentsCollect};

Future<AppLocalizations> _open(
  WidgetTester tester,
  FakePayments payments, {
  AppRole role = AppRole.centerOwner,
  Set<StaffPermission> permissions = const {},
  FakeStudents? students,
  FakeAttendance? attendance,
  String? route,
  double textScale = 1,
  Size size = const Size(1200, 4500),
}) async {
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  final l10n = await pumpApp(
    tester,
    FakeAuthRepository(signedIn(role))
      ..profile = const Profile(displayName: 'Test', teacherCode: 'ABCDEFGHJK'),
    publicRouterProvider,
    center: FakeCenter()..myPermissions = permissions,
    students: students,
    attendance: attendance,
    payments: payments,
    textScale: textScale,
  );
  if (route != null) {
    final context = tester.element(find.byType(Scaffold).first);
    ProviderScope.containerOf(context)
        .read(publicRouterProvider)
        .push(route)
        .ignore();
    await tester.pumpAndSettle();
  }
  return l10n;
}

Finder _field(String label) => find.widgetWithText(TextFormField, label);

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tapOn(tester, finder);
  await tester.pumpAndSettle();
}

Future<void> _tapText(WidgetTester tester, String text) =>
    _tap(tester, find.text(text).last);

Finder _inDialog(String text) => find.descendant(
  of: find.byType(AlertDialog),
  matching: find.widgetWithText(FilledButton, text),
);

void main() {
  final account = PaymentRoutes.account('st0');

  testWidgets('account: collect all, partly, once whatever the network does', (
    tester,
  ) async {
    final fake = FakePayments();
    final l10n = await _open(tester, fake, route: account);
    expect(find.text(l10n.owes('250.00 ج.م')), findsOneWidget);
    expect(find.text(l10n.endingMark), findsOneWidget);
    expect(find.text(l10n.sessionsOf(0, 4)), findsOneWidget);

    await _tapText(tester, l10n.collectDues);
    final amount = _field(l10n.amountLabel);
    for (final (text, message) in [
      ('250.01', l10n.amountTooBig('250.00 ج.م')),
      ('0', l10n.amountRule),
      ('x', l10n.priceRule),
    ]) {
      await tester.enterText(amount, text);
      await _tap(tester, _inDialog(l10n.collectPart));
      expect(find.text(message), findsOneWidget);
    }
    expect(fake.calls, isEmpty);

    await tester.enterText(amount, '١٠٠');
    await _tapText(tester, l10n.methodWallet);
    fake.failNext = const NetworkFailure();
    await _tap(tester, _inDialog(l10n.collectPart));
    await _tap(tester, _inDialog(l10n.collectPart));
    expect(fake.calls, List.filled(2, 'collect st0 null 10000 wallet'));
    expect(fake.requests.toSet(), hasLength(1), reason: 'the same request');
    expect(find.text(l10n.collected('100.00 ج.م')), findsOneWidget);

    await _tapText(tester, l10n.showReceipt);
    expect(find.textContaining('2026-7'), findsOneWidget);
    expect(find.textContaining('2026-8'), findsOneWidget);
    expect(find.text(l10n.receiptTotal), findsOneWidget);
    await _tapText(tester, l10n.shareReceipt);
    await _tapText(tester, l10n.printReceipt);
    expect(fake.calls.skip(2), ['share', 'print']);
    expect(fake.papers.first.blocks, hasLength(2));
  });

  testWidgets('account: one debt, and cancelling an unpaid one', (
    tester,
  ) async {
    final fake = FakePayments();
    final l10n = await _open(tester, fake, route: account);
    await _tap(
      tester,
      find.widgetWithText(FilledButton, l10n.collectPart).at(2),
    );
    await _tap(tester, _inDialog(l10n.collectPart));
    expect(fake.calls.last, 'collect st0 m1 15000 cash');

    // Only the two sessions have no money on them.
    final cancel = find.widgetWithText(TextButton, l10n.forgiveSession);
    expect(cancel, findsNWidgets(2));
    await _tap(tester, cancel.first);
    await _tap(tester, _inDialog(l10n.forgiveSession));
    expect(find.text(l10n.reasonRule), findsOneWidget);
    await tester.enterText(_field(l10n.reasonLabel), 'اتعمل غلط');
    await _tap(tester, _inDialog(l10n.forgiveSession));
    expect(fake.calls.last, 'cancel d2 اتعمل غلط');
  });

  testWidgets('sell: start, sessions covered, discount, confirmation', (
    tester,
  ) async {
    final fake = FakePayments();
    final l10n = await _open(tester, fake, route: PaymentRoutes.sell('st0'));
    await _tapText(tester, 'علمي');
    // From the first unpaid session, which the package then covers.
    expect(find.text(l10n.startUnpaid(l10n.day('2026-12-12'))), findsOneWidget);
    final covered = l10n.coversSessions(2, '100.00 ج.م');
    expect(find.text(covered), findsOneWidget);
    await _tapText(tester, l10n.startToday);
    expect(find.text(covered), findsNothing);
    await _tapText(tester, l10n.startUnpaid(l10n.day('2026-12-12')));

    await _tapText(tester, l10n.giveDiscount);
    await tester.enterText(_field(l10n.discountAmount), '600');
    await _tapText(tester, l10n.sellAction);
    expect(find.text(l10n.discountTooBig), findsOneWidget);
    expect(find.text(l10n.reasonRule), findsOneWidget);
    await tester.enterText(_field(l10n.discountAmount), '50');
    await tester.enterText(_field(l10n.discountReason), 'أخوه هنا');
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextFormField, '450'), findsOneWidget);
    await tester.enterText(_field(l10n.paidNow), '200');
    await _tapText(tester, l10n.methodBank);
    await _tapText(tester, l10n.sellAction);
    for (final part in [
      l10n.sellPaidBody('200.00 ج.م', l10n.methodBank),
      l10n.sellLeftBody('250.00 ج.م'),
      l10n.discountOf('50.00 ج.م'),
      covered,
    ]) {
      expect(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.textContaining(part),
        ),
        findsOneWidget,
      );
    }
    fake.failNext = const ConflictFailure();
    await _tap(tester, _inDialog(l10n.sellAction));
    expect(find.text(l10n.sellConflict), findsOneWidget);
    await _tapText(tester, l10n.sellAction);
    await _tap(tester, _inDialog(l10n.sellAction));
    expect(
      fake.calls.last,
      'sell st0 pv1 2026-12-12 -5000 أخوه هنا 20000 bank',
    );
    expect(fake.requests.toSet(), hasLength(1));
    expect(find.text(l10n.sold), findsOneWidget);
  });

  testWidgets('sell: staff give no discount, may take nothing now', (
    tester,
  ) async {
    final fake = FakePayments();
    final l10n = await _open(
      tester,
      fake,
      role: AppRole.centerStaff,
      permissions: _collect,
      route: PaymentRoutes.sell('st0', renew: 'm1'),
    );
    // This month is there already.
    expect(find.text(l10n.startThisMonth('ديسمبر 2026')), findsNothing);
    expect(find.text(l10n.startNextMonth('يناير 2027')), findsOneWidget);
    expect(find.text(l10n.giveDiscount), findsNothing);
    await tester.enterText(_field(l10n.paidNow), '0');
    await _tapText(tester, l10n.sellAction);
    await _tap(tester, _inDialog(l10n.sellAction));
    expect(fake.calls.last, 'sell st0 pr1 2027-01-01 -0 null 0 cash');
  });

  testWidgets('receipts: find, page, void and refund', (tester) async {
    final fake = FakePayments();
    final l10n = await _open(tester, fake, route: PaymentRoutes.receipts);
    expect(find.textContaining(l10n.receiptRefund), findsOneWidget);
    await tester.scrollUntilVisible(
      find.textContaining(RegExp(r'2026-5\D')),
      900,
      scrollable: find.byType(Scrollable).last,
    );
    expect(fake.calls, [
      'receipts null null null null',
      'receipts null null null 11',
    ]);
    await tester.enterText(find.byType(TextField), '٢٠٢٦-١٢');
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(fake.calls.last, 'receipts null 2026-12 null null');

    await _tap(tester, find.byType(ListTile).at(4));
    await _tapText(tester, l10n.voidPayment);
    expect(
      find.text(l10n.voidPaymentBody('200.00 ج.م', 'طالب 1001')),
      findsOneWidget,
    );
    await tester.enterText(_field(l10n.reasonLabel), 'طالب غلط');
    fake.failNext = const ConflictFailure();
    await _tap(tester, _inDialog(l10n.voidPayment));
    expect(find.text(l10n.reverseConflict), findsOneWidget);
    await _tap(tester, _inDialog(l10n.voidPayment));
    expect(fake.calls, contains('void p52 طالب غلط'));

    await _tapText(tester, l10n.refundPayment);
    await tester.enterText(_field(l10n.amountLabel), '50');
    await tester.enterText(_field(l10n.reasonLabel), 'سافر');
    await _tap(tester, _inDialog(l10n.refundPayment));
    expect(fake.calls, contains('refund p52 5000 cash سافر'));
  });

  testWidgets('receipts: what was taken back cannot be again', (tester) async {
    final fake = FakePayments()
      ..receiptJson = (id) => {
        ...FakePayments.receipt(id),
        'voided': true,
        'returned_piasters': 20000,
      };
    final l10n = await _open(
      tester,
      fake,
      route: PaymentRoutes.receipt(['p7']),
    );
    expect(find.text(l10n.receiptCancelledMark), findsOneWidget);
    expect(find.text(l10n.voidPayment), findsNothing);
    expect(find.text(l10n.refundPayment), findsNothing);
  });

  testWidgets('dues and renewals: filter, one tap to act', (tester) async {
    final fake = FakePayments();
    final l10n = await _open(tester, fake, route: PaymentRoutes.dues);
    await _tap(tester, find.widgetWithText(FilterChip, 'فيزياء · تالتة ثانوي'));
    expect(fake.calls.last, 'dues sub1');
    await _tapText(tester, l10n.collectPart);
    await _tap(tester, _inDialog(l10n.collectPart));
    expect(fake.calls.skip(2), [
      'collect st0 null 25000 cash',
      'dues sub1',
    ], reason: 'the list loads again');

    final context = tester.element(find.byType(Scaffold).first);
    ProviderScope.containerOf(context)
        .read(publicRouterProvider)
        .go(PaymentRoutes.renewals);
    await tester.pumpAndSettle();
    expect(find.textContaining(l10n.stateUsedUp), findsOneWidget);
    expect(find.textContaining(l10n.sessionsLeft(2)), findsOneWidget);
    await _tap(
      tester,
      find.widgetWithText(FilledButton, l10n.renewAction).at(1),
    );
    expect(find.text(l10n.startNextMonth('يناير 2027')), findsOneWidget);
  });

  testWidgets('at the door: subscribe then record, or collect what he owes', (
    tester,
  ) async {
    final fake = FakePayments();
    final students = FakeStudents();
    const row = {
      'id': 'st0',
      'student_number': 1001,
      'full_name': 'طالب 1001',
      'activated': true,
    };
    final attendance = FakeAttendance()
      ..answers.addAll([
        {'result': 'no_subscription', 'student': row},
        {'result': 'recorded', 'student': row, 'due_piasters': 25000},
      ]);
    final l10n = await _open(
      tester,
      fake,
      role: AppRole.centerStaff,
      permissions: {..._collect, StaffPermission.attendanceRecord},
      students: students,
      attendance: attendance,
      route: AttendanceRoutes.scan('cs1'),
    );
    students.scan('CP1.AAAAAAAAAAAAAAAA');
    await tester.pumpAndSettle();
    await _tapText(tester, l10n.makeSubscription);
    await _tapText(tester, 'علمي');
    await _tapText(tester, l10n.sellAction);
    await _tap(tester, _inDialog(l10n.sellAction));
    // He is recorded without another scan.
    expect(attendance.calls.where((c) => c.startsWith('record')), hasLength(2));
    expect(find.text(l10n.resultRecorded), findsOneWidget);
    await _tapText(tester, l10n.collectDues);
    await _tap(tester, _inDialog(l10n.collectPart));
    expect(fake.calls.last, 'collect st0 null 25000 cash');
    expect(find.text(l10n.resultRecorded), findsNothing);
    expect(
      attendance.calls.last,
      isNot(contains(AttendanceStatus.absent.name)),
    );
  });

  testWidgets('the student reads his own and changes nothing', (tester) async {
    final fake = FakePayments();
    final l10n = await _open(tester, fake, role: AppRole.student);
    await openTab(tester, l10n.navAccount);
    expect(find.text(l10n.iOwe('250.00 ج.م')), findsOneWidget);
    for (final text in [
      l10n.collectDues,
      l10n.collectPart,
      l10n.newSubscription,
      l10n.cancelSubscription,
      l10n.forgiveSession,
    ]) {
      expect(find.text(text), findsNothing);
    }
    await _tapText(tester, l10n.receiptsTitle);
    await _tap(tester, find.byType(ListTile).at(4));
    expect(find.text(l10n.shareReceipt), findsOneWidget);
    expect(find.text(l10n.voidPayment), findsNothing);
  });

  testWidgets('each permission opens only its part', (tester) async {
    for (final (permissions, dues, receipts, act) in [
      (_collect, true, true, true),
      ({StaffPermission.accountingView}, true, true, false),
      ({StaffPermission.receiptsPrint}, false, true, false),
      ({StaffPermission.studentsRead}, false, false, false),
    ]) {
      final l10n = await _open(
        tester,
        FakePayments(),
        role: AppRole.centerStaff,
        permissions: permissions,
      );
      final reason = '$permissions';
      Matcher shown(bool on) => on ? findsOneWidget : findsNothing;
      final tab = find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text(l10n.navMoney),
      );
      expect(tab, shown(receipts), reason: reason);
      if (receipts) await openTab(tester, l10n.navMoney);
      expect(find.text(l10n.duesTitle), shown(dues), reason: reason);
      expect(find.text(l10n.renewalsTitle), shown(dues), reason: reason);
      expect(find.text(l10n.receiptsTitle), shown(receipts), reason: reason);
      if (dues) {
        await _tapText(tester, l10n.duesTitle);
        expect(find.text(l10n.collectPart), shown(act), reason: reason);
      }
      await tester.pumpWidget(const SizedBox());
    }
    final l10n = await _open(
      tester,
      FakePayments(),
      role: AppRole.centerStaff,
      permissions: {StaffPermission.studentsRead},
      route: StudentRoutes.student('st0'),
    );
    expect(find.text(l10n.accountTitle), findsNothing);
  });

  testWidgets('empty lists say so', (tester) async {
    final fake = FakePayments()..empty = true;
    final l10n = await _open(tester, fake, route: PaymentRoutes.dues);
    expect(find.text(l10n.noDues), findsOneWidget);
  });

  testWidgets('small phone with large text: nothing overflows', (tester) async {
    for (final route in [
      account,
      PaymentRoutes.sell('st0'),
      PaymentRoutes.sell('st0', renew: 'm1'),
      PaymentRoutes.receipts,
      PaymentRoutes.receipt(['p7', 'p8']),
      PaymentRoutes.dues,
      PaymentRoutes.renewals,
    ]) {
      await _open(
        tester,
        FakePayments(),
        route: route,
        textScale: 2,
        size: const Size(960, 1920),
      );
      expect(tester.takeException(), isNull, reason: route);
      await tester.pumpWidget(const SizedBox());
    }
  });
}
