import 'package:centers_app/app/public_router.dart';
import 'package:centers_app/core/error/failure.dart';
import 'package:centers_app/core/export/table_export.dart';
import 'package:centers_app/core/json.dart';
import 'package:centers_app/features/attendance/domain/attendance_models.dart';
import 'package:centers_app/features/attendance/domain/offline_attendance.dart';
import 'package:centers_app/features/attendance/presentation/attendance_providers.dart';
import 'package:centers_app/features/auth/domain/app_role.dart';
import 'package:centers_app/features/auth/domain/auth_repository.dart';
import 'package:centers_app/features/auth/presentation/widgets/account_menu.dart';
import 'package:centers_app/features/catalog/domain/catalog_models.dart';
import 'package:centers_app/features/centers/domain/center_models.dart';
import 'package:centers_app/features/teachers/domain/teacher_models.dart';
import 'package:centers_app/features/teachers/presentation/teacher_providers.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_attendance.dart';
import '../../support/fake_auth_repository.dart';
import '../../support/fake_center.dart';
import '../../support/fake_offline.dart';
import '../../support/fake_students.dart';
import '../../support/pump_app.dart';

const _center = 'c1';
const _card = 'CP1.AAAAAAAAAAAAAAAA';

Future<AppLocalizations> _open(
  WidgetTester tester,
  FakeAttendance attendance, {
  AppRole role = AppRole.centerOwner,
  Set<StaffPermission> permissions = const {},
  FakeStudents? students,
  FakeOffline? offline,
  String? route,
  double textScale = 1,
  Size size = const Size(1200, 4500),
}) async {
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  final center = FakeCenter()..myPermissions = permissions;
  if (role == AppRole.teacher) {
    center.teacherOverview = TeacherOverview(
      centers: [
        TeacherCenter(
          id: _center,
          name: 'سنتر النور',
          subjects: [
            for (final row in center.subjectRows) Subject.fromJson(row),
          ],
          agreements: const [],
        ),
      ],
      invitations: const [],
      changedShares: const {},
    );
  }
  final l10n = await pumpApp(
    tester,
    FakeAuthRepository(signedIn(role))
      ..profile = const Profile(displayName: 'Test', teacherCode: 'ABCDEFGHJK'),
    publicRouterProvider,
    center: center,
    students: students ?? FakeStudents(),
    attendance: attendance,
    offline: offline,
    textScale: textScale,
  );
  if (route != null) {
    final context = tester.element(find.byType(Scaffold).first);
    ProviderScope.containerOf(context).read(publicRouterProvider).go(route);
    await tester.pumpAndSettle();
  }
  return l10n;
}

Future<void> _tap(WidgetTester tester, String text) async {
  await tapOn(tester, find.text(text).last);
  await tester.pumpAndSettle();
}

Finder _inDialog(String text) => find.descendant(
  of: find.byType(AlertDialog),
  matching: find.widgetWithText(FilledButton, text),
);

Json _answer(String result, [Json more = const {}]) => {
  'result': result,
  'student': FakeAttendance.row,
  ...more,
};

void main() {
  testWidgets('today: open sessions of earlier days first, extra session', (
    tester,
  ) async {
    final fake = FakeAttendance();
    final l10n = await _open(tester, fake);
    await _tap(tester, l10n.attendanceSection);
    expect(find.text(l10n.sessionsStillOpen), findsOneWidget);
    expect(find.text(l10n.scanAttendance), findsNWidgets(2));
    expect(find.textContaining(l10n.sessionCountsClosed(1, 0)), findsOneWidget);

    await _tap(tester, l10n.addSession);
    await tapOn(tester, _inDialog(l10n.save));
    await tester.pumpAndSettle();
    expect(fake.calls, ['create sub1 null 120 true']);
  });

  testWidgets('scan: records, ignores the same card, takes back', (
    tester,
  ) async {
    final fake = FakeAttendance();
    final students = FakeStudents();
    final l10n = await _open(
      tester,
      fake,
      students: students,
      route: AttendanceRoutes.scan('cs1'),
    );
    fake.answers.add(
      _answer('recorded', {
        'coverage': 'session_bundle',
        'sessions_left': 1,
        'ending': true,
        'due_piasters': 20000,
        'other_group': true,
      }),
    );
    students
      ..scan(_card)
      ..scan(_card);
    await tester.pumpAndSettle();
    expect(fake.calls, ['record cs1 card $_card ask']);
    expect(find.text('طالب 1001 · 1001'), findsOneWidget);
    for (final line in [
      l10n.resultRecorded,
      l10n.sessionsLeft(1),
      l10n.subscriptionEnding,
      l10n.otherGroupMark,
      l10n.owes('200.00 ج.م'),
      l10n.scannedCount(1),
    ]) {
      expect(find.text(line), findsOneWidget, reason: line);
    }

    students.scan(_card);
    await tester.pumpAndSettle();
    expect(fake.calls.length, 1, reason: 'the card is still there');

    await _tap(tester, l10n.undoRecord);
    expect(fake.calls.last, 'correct cs1 st0 null ${l10n.undoReason}');
    expect(find.text(l10n.scannedCount(0)), findsOneWidget);
  });

  testWidgets('scan: a lost answer is sent again with the same id', (
    tester,
  ) async {
    final fake = FakeAttendance()..failNext = const NetworkFailure();
    final l10n = await _open(tester, fake, route: AttendanceRoutes.scan('cs1'));
    await tester.enterText(find.byType(TextField), '١٠٠١');
    await _tap(tester, l10n.recordNumber);
    expect(fake.calls, ['record cs1 number 1001 ask']);
    await _tap(tester, l10n.retry);
    expect(find.text(l10n.resultRecorded), findsOneWidget);
    expect(fake.events, hasLength(2));
    expect(fake.events.toSet(), hasLength(1));
    expect(
      fake.events.first,
      matches(RegExp('^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab]')),
    );
  });

  testWidgets('must pay: cash or debt, by permission', (tester) async {
    for (final collect in [true, false]) {
      final fake = FakeAttendance()
        ..answers.addAll([
          _answer('must_pay', {'price_piasters': 5000}),
          _answer('recorded', {
            'coverage': 'per_session',
            if (collect) 'receipt_number': '2026-7',
          }),
        ]);
      final students = FakeStudents();
      final l10n = await _open(
        tester,
        fake,
        role: AppRole.centerStaff,
        permissions: {
          StaffPermission.attendanceRecord,
          if (collect) StaffPermission.paymentsCollect,
        },
        students: students,
        route: AttendanceRoutes.scan('cs1'),
      );
      students.scan(_card);
      await tester.pumpAndSettle();
      expect(find.text(l10n.resultMustPay('50.00 ج.م')), findsOneWidget);
      final cash = l10n.collectAmount('50.00 ج.م');
      expect(find.text(cash), collect ? findsOneWidget : findsNothing);
      await _tap(tester, collect ? cash : l10n.letIn);
      expect(
        fake.calls.last,
        'record cs1 id st0 scan ${collect ? 'paidCash' : 'letIn'}',
      );
      expect(fake.events.toSet(), hasLength(1), reason: 'one action');
      if (collect) {
        expect(find.text(l10n.paidReceipt('2026-7')), findsOneWidget);
        expect(find.text(l10n.undoRecord), findsNothing);
      }
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('refusals say why, and may add him to the subject', (
    tester,
  ) async {
    final fake = FakeAttendance()
      ..answers.addAll([
        _answer('no_subscription'),
        const {'result': 'not_found'},
        _answer('not_in_subject'),
      ]);
    final students = FakeStudents();
    final l10n = await _open(
      tester,
      fake,
      students: students,
      route: AttendanceRoutes.scan('cs1'),
    );
    Future<void> type() async {
      await tester.enterText(find.byType(TextField), '1001');
      await _tap(tester, l10n.recordNumber);
    }

    await type();
    expect(find.text(l10n.resultNoSubscription), findsOneWidget);
    await type();
    expect(find.text(l10n.resultUnknown), findsOneWidget);
    await type();
    expect(find.text(l10n.scannedCount(0)), findsOneWidget);
    await _tap(tester, l10n.addToSubject);
    expect(students.calls, ['enroll st0 sub1 g1']);
    expect(find.text(l10n.resultRecorded), findsOneWidget);
    fake.failNext = const ConflictFailure();
    await type();
    expect(find.text(l10n.sessionNotOpen), findsOneWidget);
  });

  testWidgets('teacher: his sessions, no word about money', (tester) async {
    final fake = FakeAttendance()
      ..answers.add(const {'result': 'no_subscription'});
    final students = FakeStudents();
    final l10n = await _open(
      tester,
      fake,
      role: AppRole.teacher,
      students: students,
      route: TeacherRoutes.center(_center),
    );
    await _tap(tester, l10n.attendanceSection);
    await _tap(tester, l10n.scanAttendance);
    students.scan(_card);
    await tester.pumpAndSettle();
    expect(find.text(l10n.resultSeeOffice), findsOneWidget);
    expect(find.text(l10n.resultNoSubscriptionHint), findsNothing);
  });

  testWidgets('sheet: filters, search, manual record, corrections', (
    tester,
  ) async {
    final fake = FakeAttendance();
    final l10n = await _open(
      tester,
      fake,
      route: AttendanceRoutes.session('cs1'),
    );
    expect(find.textContaining(l10n.otherGroupMark), findsOneWidget);
    expect(find.textContaining(l10n.owes('50.00 ج.م')), findsOneWidget);
    await _tap(tester, '${l10n.notRecorded} 1');
    expect(find.text('طالب 1001'), findsNothing);
    await _tap(tester, '${l10n.everyone} 4');
    await tester.enterText(find.byType(TextField), 'منى');
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(find.text('كريم عادل'), findsNothing);

    fake.answers.add(_answer('must_pay', {'price_piasters': 5000}));
    await _tap(tester, 'منى سمير');
    await _tap(tester, l10n.markPresent);
    await _tap(tester, l10n.letIn);
    expect(fake.calls, [
      'record cs1 id st1 manual ask',
      'record cs1 id st1 manual letIn',
    ]);
    expect(fake.events.toSet(), hasLength(1));

    await _tap(tester, 'منى سمير');
    await _tap(tester, l10n.markExcused);
    await _tap(tester, l10n.save);
    expect(find.text(l10n.reasonRule), findsOneWidget);
    await tester.enterText(find.byType(TextFormField), 'تعبانة');
    await _tap(tester, l10n.save);
    expect(fake.calls.last, 'correct cs1 st1 excused تعبانة');
  });

  testWidgets('sheet: undo, collect, close, cancel', (tester) async {
    final fake = FakeAttendance();
    final l10n = await _open(
      tester,
      fake,
      route: AttendanceRoutes.session('cs1'),
    );
    await _tap(tester, 'طالب 1001');
    await _tap(tester, l10n.undoRecord);
    expect(fake.calls.last, 'correct cs1 st0 null ${l10n.undoReason}');

    await _tap(tester, 'طالب 1001');
    await _tap(tester, l10n.collectAmount('50.00 ج.م'));
    expect(
      find.text(l10n.collectBody('طالب 1001', '50.00 ج.م')),
      findsOneWidget,
    );
    await tapOn(tester, _inDialog(l10n.collectAmount('50.00 ج.م')));
    await tester.pumpAndSettle();
    expect(fake.calls.last, 'collect subscription1 5000');
    expect(find.text(l10n.paidReceipt('2026-9')), findsOneWidget);

    await _tap(tester, l10n.closeSession);
    expect(find.text(l10n.closeSessionBody(1)), findsOneWidget);
    await tapOn(tester, _inDialog(l10n.closeSession));
    await tester.pumpAndSettle();
    expect(fake.calls.last, 'close cs1');

    await tester.tap(find.byIcon(Icons.more_vert));
    await tester.pumpAndSettle();
    await _tap(tester, l10n.cancelSession);
    await tester.enterText(find.byType(TextFormField), 'إجازة');
    await tapOn(tester, _inDialog(l10n.cancelSession));
    await tester.pumpAndSettle();
    expect(fake.calls.last, 'cancel cs1 إجازة');
  });

  testWidgets('closed sheet: no scan, corrections only with permission', (
    tester,
  ) async {
    final fake = FakeAttendance()
      ..status = 'closed'
      ..canEdit = false;
    final l10n = await _open(
      tester,
      fake,
      role: AppRole.centerStaff,
      permissions: {StaffPermission.attendanceRecord},
      route: AttendanceRoutes.session('cs1'),
    );
    expect(find.text(l10n.scanAttendance), findsNothing);
    await _tap(tester, 'منى سمير');
    expect(find.text(l10n.markPresent), findsNothing);
    expect(find.text(l10n.markExcused), findsNothing);
    expect(find.text(l10n.studentAttendance), findsOneWidget);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    fake.failNext = const UnauthorizedFailure();
    await tester.tap(find.byIcon(Icons.more_vert));
    await tester.pumpAndSettle();
    await _tap(tester, l10n.reopenSession);
    await tapOn(tester, _inDialog(l10n.reopenSession));
    await tester.pumpAndSettle();
    expect(find.text(l10n.reopenForbidden), findsOneWidget);
  });

  testWidgets('closed sheet: an editor gives a reason', (tester) async {
    final fake = FakeAttendance()..status = 'closed';
    final l10n = await _open(
      tester,
      fake,
      route: AttendanceRoutes.session('cs1'),
    );
    await _tap(tester, 'منى سمير');
    await _tap(tester, l10n.markPresent);
    await tester.enterText(find.byType(TextFormField), 'كانت موجودة');
    await _tap(tester, l10n.save);
    expect(fake.calls, ['record cs1 id st1 manual ask كانت موجودة']);
  });

  testWidgets('report: month, subject, absences, export', (tester) async {
    final fake = FakeAttendance();
    final l10n = await _open(
      tester,
      fake,
      route: AttendanceRoutes.report(_center),
    );
    final now = Month.of(centerToday());
    expect(fake.calls.last, 'totals $_center ${now.first} null false');
    await tester.tap(find.byTooltip(l10n.previousMonth));
    await tester.pumpAndSettle();
    await _tap(tester, 'فيزياء · تالتة ثانوي');
    await _tap(tester, l10n.absenceList);
    expect(fake.calls.last, 'totals $_center ${now.plus(-1).first} sub1 true');
    await tester.tap(find.byTooltip(l10n.exportFile));
    await tester.pumpAndSettle();
    await _tap(tester, l10n.exportCsv);
    final (table, format) = fake.exported.single;
    expect(format, ExportFormat.csv);
    expect(table.rows.single, [
      '1001',
      'طالب 1001',
      'تالتة ثانوي',
      '5',
      '2',
      '1',
    ]);
  });

  testWidgets('student sees his own month', (tester) async {
    final fake = FakeAttendance();
    final l10n = await _open(tester, fake, role: AppRole.student);
    await openTab(tester, l10n.attendanceSection);
    expect(fake.calls.last, startsWith('student null '));
    expect(find.text('حضر 3 · غاب 1'), findsOneWidget);
  });

  testWidgets('small phone and large text fit', (tester) async {
    final students = FakeStudents();
    final fake = FakeAttendance();
    for (final route in [
      AttendanceRoutes.day(_center),
      AttendanceRoutes.session('cs1'),
      AttendanceRoutes.report(_center),
      AttendanceRoutes.student('st0'),
      AttendanceRoutes.unsent,
      AttendanceRoutes.scan('cs1'),
    ]) {
      await _open(
        tester,
        fake,
        students: students,
        route: route,
        textScale: 2,
        offline: FakeOffline()
          ..records = [
            FakeOffline.record(1, cash: 5000),
            FakeOffline.record(2, problem: SyncProblem.noSubscription),
          ],
        size: const Size(1080, 1920),
      );
      expect(tester.takeException(), isNull, reason: route);
    }
    fake.answers.add(_answer('must_pay', {'price_piasters': 5000}));
    students.scan(_card);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  test('months', () {
    expect(Month.of('2026-01-31').plus(-1).first, '2025-12-01');
    expect(Month(2028, 2).last, '2028-02-29');
  });

  testWidgets('without internet: the bar, the list, and sending', (t) async {
    final offline = FakeOffline()
      ..records = [FakeOffline.record(1), FakeOffline.record(2, cash: 5000)];
    final l10n = await _open(
      t,
      FakeAttendance(),
      offline: offline,
      route: AttendanceRoutes.day(_center),
    );
    expect(find.textContaining(l10n.offlineShort), findsOneWidget);
    await t.tap(find.textContaining(l10n.waitingCount(2)));
    await t.pumpAndSettle();
    expect(find.text('منى سمير 1 · 1001'), findsOneWidget);
    expect(find.textContaining('50'), findsWidgets);
    await _tap(t, l10n.sendNow);
    expect(find.text('منى سمير 1 · 1001'), findsOneWidget);
    offline.offline = false;
    await _tap(t, l10n.sendNow);
    expect(find.text(l10n.nothingUnsent), findsOneWidget);
  });

  testWidgets('review: why, try again, and removing cash asks first', (
    t,
  ) async {
    final offline = FakeOffline()
      ..offline = false
      ..records = [
        for (final (i, p) in SyncProblem.values.indexed)
          FakeOffline.record(
            i,
            problem: p,
            cash: p == SyncProblem.cashLeft ? 5000 : null,
          ),
      ];
    final l10n = await _open(
      t,
      FakeAttendance(),
      offline: offline,
      route: AttendanceRoutes.unsent,
      size: const Size(1200, 9000),
    );
    expect(find.text(l10n.problemNoSubscriptionHint), findsOneWidget);
    await tapOn(t, find.text(l10n.tryAgain).first);
    await t.pumpAndSettle();
    expect(offline.calls, ['again e0']);
    final cash = find.ancestor(
      of: find.text(l10n.problemCashLeft),
      matching: find.byType(Card),
    );
    await tapOn(
      t,
      find.descendant(of: cash, matching: find.text(l10n.dismissRecord)),
    );
    await t.pumpAndSettle();
    expect(find.textContaining('حساباتك'), findsOneWidget);
    await _tap(t, l10n.dismissRecord);
    expect(offline.calls.last, 'dismiss e7');
    expect(find.text(l10n.problemCashLeft), findsNothing);
  });

  testWidgets('scan: saved on the phone, cash without a receipt', (t) async {
    final fake = FakeAttendance()
      ..answers.addAll([
        _answer('recorded', {'waiting': true}),
        _answer('recorded', {
          'waiting': true,
          'coverage': 'per_session',
          'cash_piasters': 5000,
        }),
        const {'result': 'not_on_phone'},
      ]);
    final students = FakeStudents();
    final l10n = await _open(
      t,
      fake,
      students: students,
      offline: FakeOffline(),
      route: AttendanceRoutes.scan('cs1'),
    );
    students.scan('${_card}1');
    await t.pumpAndSettle();
    expect(find.text(l10n.resultWaiting), findsOneWidget);
    expect(find.text(l10n.undoRecord), findsOneWidget);
    students.scan('${_card}2');
    await t.pumpAndSettle();
    expect(find.textContaining('رقم الإيصال'), findsOneWidget);
    expect(find.text(l10n.undoRecord), findsNothing);
    students.scan('${_card}3');
    await t.pumpAndSettle();
    expect(find.text(l10n.resultNotOnPhone), findsOneWidget);
  });

  testWidgets('signing out warns about records not sent', (t) async {
    final offline = FakeOffline()..records = [FakeOffline.record(1)];
    final l10n = await _open(t, FakeAttendance(), offline: offline);
    Future<void> leave() async {
      await t.tap(find.byType(AccountMenu));
      await t.pumpAndSettle();
      await t.tap(find.text(l10n.signOut).last);
      await t.pumpAndSettle();
    }

    await leave();
    expect(find.text(l10n.signOutUnsent(1)), findsOneWidget);
    await _tap(t, l10n.cancel);
    expect(find.textContaining('Test'), findsWidgets);
    offline.offline = false;
    await leave();
    expect(find.text(l10n.signOutUnsent(1)), findsNothing);
    expect(find.textContaining('Test'), findsNothing);
  });
}
