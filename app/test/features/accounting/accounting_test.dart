import 'package:centers_app/app/public_router.dart';
import 'package:centers_app/core/error/failure.dart';
import 'package:centers_app/core/export/table_export.dart';
import 'package:centers_app/features/accounting/presentation/accounting_providers.dart';
import 'package:centers_app/features/attendance/domain/attendance_models.dart';
import 'package:centers_app/features/auth/domain/app_role.dart';
import 'package:centers_app/features/auth/domain/auth_repository.dart';
import 'package:centers_app/features/centers/domain/center_models.dart';
import 'package:centers_app/features/teachers/presentation/teacher_providers.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_accounting.dart';
import '../../support/fake_attendance.dart';
import '../../support/fake_auth_repository.dart';
import '../../support/fake_center.dart';
import '../../support/pump_app.dart';

Future<AppLocalizations> _open(
  WidgetTester tester,
  FakeAccounting accounting, {
  AppRole role = AppRole.centerOwner,
  Set<StaffPermission> permissions = const {},
  FakeAttendance? files,
  String? route,
  double textScale = 1,
  Size size = const Size(1200, 6000),
}) async {
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  final l10n = await pumpApp(
    tester,
    FakeAuthRepository(signedIn(role))
      ..profile = const Profile(displayName: 'Test', teacherCode: 'ABCDEFGHJK'),
    publicRouterProvider,
    center: FakeCenter()..myPermissions = permissions,
    attendance: files,
    accounting: accounting,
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
  final report = AccountingRoutes.teacher('t1');
  final month = Month.of(centerToday());

  testWidgets('center: the month, every teacher, and closing it', (
    tester,
  ) async {
    final fake = FakeAccounting();
    final l10n = await _open(tester, fake);
    await openTab(tester, l10n.navMoney);
    await _tap(tester, find.text(l10n.accountsTitle));
    expect(find.text('9,000.00 ج.م'), findsOneWidget);
    expect(find.text(l10n.balanceLine('1,500.00 ج.م')), findsOneWidget);
    // Below zero is said in words.
    expect(find.text(l10n.overpaidLine('50.00 ج.م')), findsOneWidget);
    expect(find.text(l10n.leftCenterMark), findsOneWidget);
    expect(find.text(l10n.shareWaitingNote), findsOneWidget);

    // Asks first. It closes the month it names, not the one on screen.
    final close = find.widgetWithText(OutlinedButton, l10n.closeMonth);
    await _tap(tester, close);
    await _tap(tester, find.text(l10n.cancel));
    expect(fake.calls.where((c) => c.startsWith('close')), isEmpty);
    await _tap(tester, close);
    await _tap(tester, _inDialog(l10n.closeMonth));
    expect(fake.calls, contains('close 2026-11-01'));
    expect(find.text(l10n.monthClosedDone), findsOneWidget);
    expect(find.text(l10n.monthToCloseHint), findsNothing);

    await _tap(tester, find.byTooltip(l10n.previousMonth));
    expect(fake.calls.last, 'month ${month.plus(-1).first}');
    await _tap(tester, find.text('أ. سامي'));
    expect(fake.calls.last, 'report c1 t1 ${month.first} ${month.last}');
  });

  testWidgets('report: figures, each subject, file', (tester) async {
    final files = FakeAttendance();
    final fake = FakeAccounting()..closed = true;
    final l10n = await _open(tester, fake, files: files, route: report);
    expect(find.text(l10n.calcFor('أ. سامي')), findsOneWidget);
    expect(find.text(l10n.monthClosedNote), findsOneWidget);
    expect(find.text('6,000.00 ج.م'), findsOneWidget);
    expect(find.text(l10n.collectedLabel), findsOneWidget);
    await _tap(tester, find.text('فيزياء · تالتة ثانوي'));
    expect(find.text(l10n.collectedLabel), findsNWidgets(2));
    expect(find.text('800.00 ج.م'), findsOneWidget);

    await _tap(tester, find.byTooltip(l10n.exportFile));
    await _tap(tester, find.text(l10n.exportPdf));
    final (table, format) = files.exported.single;
    expect(format, ExportFormat.pdf);
    expect(
      table.rows,
      anyElement([
        'كيمياء · تالتة ثانوي',
        l10n.teacherDuesLabel,
        '2,400.00 ج.م',
      ]),
    );
    expect(table.rows.first.first, l10n.allSubjectsTotal);
  });

  testWidgets('report: any period, then back to the month', (tester) async {
    final fake = FakeAccounting();
    final l10n = await _open(
      tester,
      fake,
      route: report,
      size: const Size(2400, 2400),
    );
    await _tap(tester, find.byTooltip(l10n.previousMonth));
    await _tap(tester, find.byTooltip(l10n.pickPeriod));
    final dialog = tester.widget<DateRangePickerDialog>(
      find.byType(DateRangePickerDialog),
    );
    Navigator.pop(
      tester.element(find.byType(DateRangePickerDialog)),
      DateTimeRange(start: DateTime(2026, 9, 5), end: DateTime(2026, 10, 9)),
    );
    expect(dialog.lastDate, DateTime.parse(centerToday()));
    await tester.pumpAndSettle();
    expect(fake.calls.last, 'report c1 t1 2026-09-05 2026-10-09');
    await _tap(tester, find.byTooltip(l10n.backToMonth));
    final back = month.plus(-1);
    expect(fake.calls.last, 'report c1 t1 ${back.first} ${back.last}');
  });

  testWidgets('pay: at most the balance, once whatever the network does', (
    tester,
  ) async {
    final fake = FakeAccounting();
    final l10n = await _open(
      tester,
      fake,
      role: AppRole.centerStaff,
      permissions: {
        StaffPermission.cashboxManage,
        StaffPermission.accountingView,
      },
      route: report,
    );
    await _tap(tester, find.widgetWithText(FilledButton, l10n.payTeacher));
    final amount = _field(l10n.amountLabel);
    for (final (text, message) in [
      ('1500.01', l10n.amountTooBig('1,500.00 ج.م')),
      ('0', l10n.amountRule),
      ('x', l10n.priceRule),
    ]) {
      await tester.enterText(amount, text);
      await _tap(tester, _inDialog(l10n.payTeacher));
      expect(find.text(message), findsOneWidget);
    }
    expect(fake.requests, isEmpty);

    await tester.enterText(amount, '1000');
    await tester.enterText(_field(l10n.payNoteLabel), ' دفعة ');
    fake.failNext = const NetworkFailure();
    await _tap(tester, _inDialog(l10n.payTeacher));
    fake.failNext = const ConflictFailure();
    await _tap(tester, _inDialog(l10n.payTeacher));
    expect(find.text(l10n.payTeacherConflict), findsOneWidget);
    await _tap(tester, _inDialog(l10n.payTeacher));
    expect(fake.requests, hasLength(3));
    expect(fake.requests.toSet(), hasLength(1));
    expect(fake.calls, contains('pay t1 100000 cash دفعة'));
    expect(find.text(l10n.paidTeacher('1,000.00 ج.م')), findsOneWidget);
    // The new balance is on screen.
    expect(find.text('500.00 ج.م'), findsWidgets);
  });

  testWidgets('pay is hidden without both permissions or a balance', (
    tester,
  ) async {
    for (final (role, permissions, balance) in [
      (AppRole.centerStaff, {StaffPermission.accountingView}, 1000),
      (AppRole.centerStaff, {StaffPermission.cashboxManage}, 1000),
      (AppRole.centerOwner, <StaffPermission>{}, 0),
      (AppRole.centerOwner, <StaffPermission>{}, -1000),
    ]) {
      final l10n = await _open(
        tester,
        FakeAccounting()..balance = balance,
        role: role,
        permissions: permissions,
        route: report,
      );
      expect(find.text(l10n.payTeacher), findsNothing);
      expect(
        find.text(l10n.overpaidLabel),
        balance < 0 ? findsOneWidget : findsNothing,
      );
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('payouts: next page, undo by the owner with a reason', (
    tester,
  ) async {
    final fake = FakeAccounting();
    final l10n = await _open(tester, fake, route: report);
    await _tap(tester, find.text(l10n.payoutsTitle));
    expect(find.text(l10n.payoutUndone('مبلغ غلط')), findsOneWidget);
    expect(find.text('دفعة أولى'), findsOneWidget);
    await tester.drag(find.byType(Scrollable).last, const Offset(0, -3000));
    await tester.pumpAndSettle();
    expect(fake.calls, contains('payouts c1 t1 2'));
    await tester.drag(find.byType(Scrollable).last, const Offset(0, 9000));
    await tester.pumpAndSettle();

    // The first row; the undone one has no button.
    await _tap(tester, find.byTooltip(l10n.undoPayout).first);
    await _tap(tester, _inDialog(l10n.undoPayout));
    expect(find.text(l10n.reasonRule), findsOneWidget);
    await tester.enterText(_field(l10n.reasonLabel), 'اتسجل مرتين');
    await _tap(tester, _inDialog(l10n.undoPayout));
    expect(fake.calls, contains('undo 31 اتسجل مرتين'));
    expect(find.text(l10n.payoutUndone('اتسجل مرتين')), findsOneWidget);
  });

  testWidgets('staff see payouts but cannot undo them', (tester) async {
    final l10n = await _open(
      tester,
      FakeAccounting(),
      role: AppRole.centerStaff,
      permissions: {
        StaffPermission.cashboxManage,
        StaffPermission.accountingView,
      },
      route: AccountingRoutes.center,
    );
    // Closing the month is the owner's.
    expect(find.text(l10n.closeMonth), findsNothing);
    await _tap(tester, find.text('أ. سامي'));
    await _tap(tester, find.text(l10n.payoutsTitle));
    expect(find.text(l10n.payoutBy('منى')), findsWidgets);
    expect(find.byTooltip(l10n.undoPayout), findsNothing);
  });

  testWidgets('teacher: all his centers, only his own share', (tester) async {
    final fake = FakeAccounting();
    final files = FakeAttendance();
    final l10n = await _open(tester, fake, files: files, role: AppRole.teacher);
    await openTab(tester, l10n.myAccountsTitle);
    expect(find.text('4,000.00 ج.م'), findsOneWidget);
    expect(find.text('1,450.00 ج.م'), findsOneWidget);
    await _tap(tester, find.text('أ. سامي'));
    expect(fake.calls.last, 'report t1 u-1 ${month.first} ${month.last}');
    expect(find.text(l10n.myShareLabel), findsOneWidget);
    for (final hidden in [
      l10n.collectedLabel,
      l10n.centerDuesLabel,
      l10n.unpaidLabel,
      l10n.payTeacher,
    ]) {
      expect(find.text(hidden), findsNothing);
    }
    await _tap(tester, find.byTooltip(l10n.exportFile));
    await _tap(tester, find.text(l10n.exportCsv));
    expect(
      files.exported.single.$1.rows.expand((r) => r),
      isNot(contains(l10n.collectedLabel)),
    );
    await _tap(tester, find.text(l10n.myPayoutsTitle));
    expect(find.text(l10n.payoutBy('منى')), findsNothing);
    expect(find.byTooltip(l10n.undoPayout), findsNothing);
  });

  testWidgets('staff without the permission do not see the section', (
    tester,
  ) async {
    final l10n = await _open(
      tester,
      FakeAccounting(),
      role: AppRole.centerStaff,
      permissions: {StaffPermission.cashboxManage},
    );
    expect(find.text(l10n.accountsTitle), findsNothing);
  });

  testWidgets('small phone with large text: nothing overflows', (tester) async {
    for (final (role, route) in [
      (AppRole.centerOwner, AccountingRoutes.center),
      (AppRole.centerOwner, report),
      (AppRole.teacher, AccountingRoutes.mine),
      (AppRole.teacher, AccountingRoutes.mineIn('c1')),
    ]) {
      await _open(
        tester,
        FakeAccounting(),
        role: role,
        route: route,
        textScale: 2,
        size: const Size(960, 1920),
      );
      expect(tester.takeException(), isNull, reason: route);
      await tester.pumpWidget(const SizedBox());
    }
  });
}
