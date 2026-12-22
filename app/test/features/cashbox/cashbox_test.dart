import 'package:centers_app/app/public_router.dart';
import 'package:centers_app/core/error/failure.dart';
import 'package:centers_app/core/money/money.dart';
import 'package:centers_app/features/attendance/domain/attendance_models.dart';
import 'package:centers_app/features/auth/domain/app_role.dart';
import 'package:centers_app/features/cashbox/presentation/cash_providers.dart';
import 'package:centers_app/features/centers/domain/center_models.dart';
import 'package:centers_app/features/payments/presentation/payment_providers.dart';
import 'package:centers_app/features/teachers/presentation/teacher_providers.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_attendance.dart';
import '../../support/fake_auth_repository.dart';
import '../../support/fake_cash.dart';
import '../../support/fake_center.dart';
import '../../support/pump_app.dart';

Future<AppLocalizations> _open(
  WidgetTester tester,
  FakeCash cash, {
  AppRole role = AppRole.centerOwner,
  Set<StaffPermission> permissions = const {},
  FakeAttendance? files,
  String? route,
  double textScale = 1,
  Size size = const Size(1200, 5000),
}) async {
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  final l10n = await pumpApp(
    tester,
    FakeAuthRepository(signedIn(role)),
    publicRouterProvider,
    center: FakeCenter()..myPermissions = permissions,
    attendance: files,
    cash: cash,
    textScale: textScale,
  );
  if (route != null) {
    ProviderScope.containerOf(tester.element(find.byType(Scaffold).first))
        .read(publicRouterProvider)
        .push(route)
        .ignore();
    await tester.pumpAndSettle();
  }
  return l10n;
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tapOn(tester, finder);
  await tester.pumpAndSettle();
}

Finder _field(String label) => find.widgetWithText(TextFormField, label);

Finder _inDialog(String text) => find.descendant(
  of: find.byType(AlertDialog),
  matching: find.widgetWithText(FilledButton, text),
);

void main() {
  String egp(AppLocalizations l10n, int pounds) =>
      l10n.money(Money.fromPounds(pounds));

  testWidgets('the drawer, and an expense sent twice', (tester) async {
    final cash = FakeCash();
    final l10n = await _open(
      tester,
      cash,
      role: AppRole.centerStaff,
      permissions: {StaffPermission.cashboxManage},
    );
    await _tap(tester, find.text(l10n.cashboxTitle));
    expect(find.text(egp(l10n, 1300)), findsOneWidget);
    expect(find.text(l10n.cashPutIn), findsNothing);

    await _tap(tester, find.widgetWithText(OutlinedButton, l10n.addExpense));
    await _tap(tester, _inDialog(l10n.recordEntry));
    expect(find.text(l10n.priceRule), findsOneWidget);
    expect(find.text(l10n.cashCategoryRule), findsOneWidget);
    await tester.enterText(_field(l10n.amountLabel), '٧٥٫٥');
    // Names used before come first, then the common ones.
    await _tap(tester, find.widgetWithText(ActionChip, 'أدوات'));
    await _tap(tester, find.widgetWithText(ActionChip, 'إيجار'));
    await tester.enterText(_field(l10n.payNoteLabel), ' ديسمبر ');
    cash.failNext = const NetworkFailure();
    await _tap(tester, _inDialog(l10n.recordEntry));
    expect(find.text(l10n.failureNetwork), findsOneWidget);
    await _tap(tester, _inDialog(l10n.recordEntry));
    expect(
      cash.calls.where((c) => c.startsWith('save')),
      List.filled(2, 'save expense 7550 cash إيجار ديسمبر null'),
    );
    expect(cash.requests.toSet(), hasLength(1));
    // The figures load again.
    expect(cash.calls.last, 'today');
  });

  testWidgets('cash moved has no item and no method', (tester) async {
    final cash = FakeCash();
    final l10n = await _open(tester, cash, route: CashRoutes.box);
    await _tap(tester, find.text(l10n.takeCashOut));
    expect(find.text(l10n.takeOutHint), findsOneWidget);
    expect(_field(l10n.cashCategoryLabel), findsNothing);
    expect(find.text(l10n.methodLabel), findsNothing);
    await tester.enterText(_field(l10n.amountLabel), '1000');
    await _tap(tester, _inDialog(l10n.recordEntry));
    expect(cash.calls, contains('save take_out 100000 cash null null null'));
  });

  testWidgets('closing: difference shown, note asked, figures checked', (
    tester,
  ) async {
    final cash = FakeCash();
    final l10n = await _open(tester, cash, route: CashRoutes.box);
    await _tap(tester, find.widgetWithText(FilledButton, l10n.closeCashDay));
    final close = find.widgetWithText(FilledButton, l10n.closeCashDay).last;
    await _tap(tester, close);
    expect(find.text(l10n.priceRule), findsOneWidget);
    await tester.enterText(_field(l10n.cashCounted), '1310');
    await tester.pump();
    expect(find.text(l10n.cashOver(egp(l10n, 10))), findsOneWidget);
    await tester.enterText(_field(l10n.cashCounted), '1295');
    await tester.pump();
    expect(find.text(l10n.cashShort(egp(l10n, 5))), findsOneWidget);
    await _tap(tester, close);
    expect(find.text(l10n.cashNoteNeeded), findsOneWidget);
    expect(cash.calls.where((c) => c.startsWith('close')), isEmpty);
    await tester.enterText(_field(l10n.payNoteLabel), 'فكة ناقصة');
    await _tap(tester, close);
    expect(find.textContaining(l10n.cashShort(egp(l10n, 5))), findsNWidgets(2));
    // Somebody paid meanwhile: refused, and the new figure is loaded.
    cash
      ..failNext = const ConflictFailure()
      ..expected = 140000;
    await _tap(tester, _inDialog(l10n.closeCashDay));
    expect(find.text(l10n.closeCashConflict), findsOneWidget);
    expect(find.text(l10n.cashShort(egp(l10n, 105))), findsOneWidget);
    await tester.enterText(_field(l10n.cashCounted), '1400');
    await tester.pump();
    expect(find.text(l10n.cashExact), findsOneWidget);
    await _tap(tester, close);
    await _tap(tester, _inDialog(l10n.closeCashDay));
    expect(cash.calls.where((c) => c.startsWith('close')), [
      'close ${centerToday()} 130000 129500 فكة ناقصة',
      'close ${centerToday()} 140000 140000 فكة ناقصة',
    ]);
    expect(find.text(l10n.cashDayClosed), findsOneWidget);
    expect(find.text(l10n.cashExpectedNow), findsOneWidget);
  });

  testWidgets('a forgotten day: warned, and yesterday can be closed alone', (
    tester,
  ) async {
    final today = DateTime.parse('${centerToday()}T00:00:00Z');
    String ago(int n) =>
        '${today.subtract(Duration(days: n))}'.substring(0, 10);
    final cash = FakeCash()
      ..waitingFrom = ago(3)
      ..openFrom = ago(5);
    final l10n = await _open(tester, cash, route: CashRoutes.box);
    expect(find.text(l10n.cashDaysWaiting(l10n.day(ago(3)))), findsOneWidget);
    await _tap(tester, find.widgetWithText(OutlinedButton, l10n.addExpense));
    expect(
      find.text(l10n.cashEntryDay(l10n.day(centerToday()))),
      findsOneWidget,
    );
    await _tap(tester, find.text(l10n.cancel));
    await _tap(tester, find.widgetWithText(FilledButton, l10n.closeCashDay));
    expect(
      find.text(l10n.closeCovers(l10n.day(ago(3)), l10n.day(centerToday()))),
      findsOneWidget,
    );
    await _tap(tester, find.text(l10n.yesterdayLabel));
    expect(cash.calls.last, 'preview ${ago(1)}');
  });

  testWidgets('after the close new money counts for tomorrow', (tester) async {
    final cash = FakeCash()..todayClosed = true;
    final l10n = await _open(tester, cash, route: CashRoutes.box);
    expect(find.text(l10n.cashTodayClosed), findsOneWidget);
    expect(find.text(l10n.closeCashDay), findsNothing);
  });

  testWidgets('entries: filter, who, undo own ones only', (tester) async {
    final cash = FakeCash();
    final l10n = await _open(
      tester,
      cash,
      role: AppRole.centerStaff,
      permissions: {StaffPermission.cashboxManage},
      route: CashRoutes.entries,
    );
    expect(find.textContaining('طالب 1001'), findsOneWidget);
    expect(
      find.textContaining(l10n.receiptNumberLine('2026-14')),
      findsOneWidget,
    );
    expect(find.text(l10n.payoutUndone('مبلغ غلط')), findsOneWidget);
    // Not the payment, not somebody else's, not the undone one.
    expect(find.byTooltip(l10n.undoCashEntry), findsOneWidget);
    await _tap(tester, find.byTooltip(l10n.undoCashEntry));
    await _tap(tester, _inDialog(l10n.undoCashEntry));
    expect(find.text(l10n.reasonRule), findsOneWidget);
    await tester.enterText(_field(l10n.reasonLabel), 'مبلغ غلط');
    await _tap(tester, _inDialog(l10n.undoCashEntry));
    expect(cash.calls, contains('undo 9 مبلغ غلط'));
    await _tap(tester, find.widgetWithText(ChoiceChip, l10n.cashOtherIncome));
    expect(cash.calls.last, contains(' income null'));
    expect(find.byType(ListTile), findsOneWidget);
  });

  testWidgets('owner: closed days and reopening the last one', (tester) async {
    final cash = FakeCash();
    final l10n = await _open(tester, cash, route: CashRoutes.days);
    expect(find.text(l10n.cashShort(egp(l10n, 5))), findsOneWidget);
    expect(find.text(l10n.cashExact), findsOneWidget);
    await _tap(tester, find.text(l10n.day('2026-12-18')));
    expect(find.text(l10n.reopenCashDay), findsNothing);
    await _tap(tester, find.text(l10n.day('2026-12-21')));
    expect(
      find.text(l10n.reopenedLine('صاحب السنتر', 'عدّيت غلط')),
      findsOneWidget,
    );
    await _tap(tester, find.text(l10n.reopenCashDay));
    await tester.enterText(_field(l10n.reasonLabel), 'نسيت مصروف');
    cash.failNext = const ConflictFailure();
    await _tap(tester, _inDialog(l10n.reopenCashDay));
    expect(find.text(l10n.reopenConflict), findsOneWidget);
    await _tap(tester, _inDialog(l10n.reopenCashDay));
    expect(cash.calls, contains('reopen 2026-12-21 نسيت مصروف'));
  });

  testWidgets('staff cannot reopen, and need the permission', (tester) async {
    final l10n = await _open(
      tester,
      FakeCash(),
      role: AppRole.centerStaff,
      permissions: {StaffPermission.accountingView},
      route: CashRoutes.days,
    );
    await _tap(tester, find.text(l10n.day('2026-12-21')));
    expect(find.text(l10n.reopenCashDay), findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text(l10n.cashboxTitle), findsNothing);
  });

  testWidgets('report: every section, and the file says the same', (
    tester,
  ) async {
    final files = FakeAttendance();
    final cash = FakeCash();
    final l10n = await _open(
      tester,
      cash,
      files: files,
      route: CashRoutes.report,
    );
    final month = Month.of(centerToday());
    expect(cash.calls.last, 'report ${month.first} ${month.last}');
    expect(find.text(egp(l10n, 4370)), findsOneWidget);
    expect(find.text('${l10n.cashExpenses} · إيجار'), findsOneWidget);
    expect(find.text(l10n.byDay), findsOneWidget);
    await _tap(tester, find.byTooltip(l10n.exportFile));
    await _tap(tester, find.text(l10n.exportPdf));
    final rows = files.exported.single.$1.rows;
    expect(rows, hasLength(8 + 2 + 2 + 1 + 1));
    expect(rows[5], [l10n.cashSummary, l10n.cashNet, egp(l10n, 4370)]);
  });

  for (final (name, route) in [
    ('drawer', CashRoutes.box),
    ('close', CashRoutes.close),
    ('entries', CashRoutes.entries),
    ('days', CashRoutes.days),
    ('report', CashRoutes.report),
  ]) {
    testWidgets('$name fits a small phone with large text', (tester) async {
      tester.view.devicePixelRatio = 1;
      await _open(
        tester,
        FakeCash()..waitingFrom = '2026-12-01',
        route: route,
        textScale: 2,
        size: const Size(360, 640),
      );
      expect(tester.takeException(), isNull);
      await tester.drag(find.byType(Scrollable).last, const Offset(0, -2500));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  }
}
