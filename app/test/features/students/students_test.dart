import 'package:centers_app/app/public_router.dart';
import 'package:centers_app/core/error/failure.dart';
import 'package:centers_app/features/auth/domain/app_role.dart';
import 'package:centers_app/features/auth/domain/auth_repository.dart';
import 'package:centers_app/features/centers/domain/center_models.dart';
import 'package:centers_app/features/students/domain/student_import.dart';
import 'package:centers_app/features/students/presentation/student_providers.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_auth_repository.dart';
import '../../support/fake_center.dart';
import '../../support/fake_students.dart';
import '../../support/pump_app.dart';

Future<AppLocalizations> _open(
  WidgetTester tester,
  FakeStudents students, {
  AppRole role = AppRole.centerOwner,
  Set<StaffPermission> permissions = const {},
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
    textScale: textScale,
  );
  if (route != null) {
    final context = tester.element(find.byType(Scaffold).first);
    ProviderScope.containerOf(context).read(publicRouterProvider).go(route);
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
  testWidgets('list pages, searches with Arabic digits and filters', (
    tester,
  ) async {
    final fake = FakeStudents();
    final l10n = await _open(tester, fake, route: StudentRoutes.list);
    expect(find.text('طالب 1001'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('طالب 1060'),
      600,
      scrollable: find.byType(Scrollable).last,
    );
    expect(fake.calls, ['search  null false null', 'search  null false 1050']);

    await tester.enterText(find.byType(TextField), '١٠٠٣');
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(fake.calls.last, 'search 1003 null false null');

    await _tap(tester, find.widgetWithText(FilterChip, 'فيزياء · تالتة ثانوي'));
    expect(fake.calls.last, 'search 1003 sub1 false null');
    expect(find.text(l10n.addStudent), findsOneWidget);
  });

  testWidgets('register: checks, saves once, shows the code once', (
    tester,
  ) async {
    final fake = FakeStudents();
    final l10n = await _open(tester, fake, route: StudentRoutes.list);
    await _tapText(tester, l10n.addStudent);
    await _tap(tester, _inDialog(l10n.save));
    expect(find.text(l10n.nameTooShort), findsOneWidget);

    await tester.enterText(_field(l10n.fullNameLabel), 'سارة محمود');
    await tester.enterText(_field(l10n.studentPhoneOptional), '٠١٠٠٠٠٠٠٠٠٩');
    await tester.enterText(_field(l10n.guardianPhoneLabel), '01100000009');
    await _tap(tester, _inDialog(l10n.save));
    expect(find.text(l10n.fieldRequired), findsOneWidget);
    expect(fake.calls.where((c) => c.startsWith('register')), isEmpty);

    await tester.enterText(_field(l10n.guardianNameOptional), 'محمود');
    await _tapText(tester, l10n.subjectLater);
    await _tapText(tester, 'فيزياء · تالتة ثانوي');
    await _tapText(tester, l10n.chooseGroup);
    await _tapText(tester, 'مجموعة السبت');
    await _tapText(tester, l10n.consentNone);
    await _tapText(tester, l10n.consentPaper);
    fake.failNext = const ConflictFailure();
    await _tap(tester, _inDialog(l10n.save));
    expect(find.text(l10n.studentNumberTaken), findsOneWidget);
    await _tap(tester, _inDialog(l10n.save));

    final call = fake.calls.lastWhere((c) => c.startsWith('register'));
    expect(call, contains('phone: 01000000009'));
    expect(call, contains('phone: 01100000009'));
    expect(call, contains('paper'));
    expect(call, contains('groupId: g1, subjectId: sub1'));
    expect(find.text('ABCD2345'), findsOneWidget);
    expect(find.text('1061'), findsOneWidget);
    await _tapText(tester, l10n.shareCard);
    expect(fake.files.shared, isTrue);
    expect(fake.files.printed.single.activationCode, 'ABCD2345');
    await _tapText(tester, l10n.done);
    expect(find.text('ABCD2345'), findsNothing);
  });

  testWidgets('student page: every action reaches the server', (tester) async {
    final fake = FakeStudents();
    final l10n = await _open(tester, fake, route: StudentRoutes.student('st0'));
    expect(find.text('بيقعد قدام'), findsOneWidget);
    final menu = find.descendant(
      of: find.byType(AppBar),
      matching: find.byType(PopupMenuButton<VoidCallback>),
    );

    await _tap(tester, menu);
    await _tapText(tester, l10n.editStudent);
    await tester.enterText(_field(l10n.fullNameLabel), 'اسم جديد');
    await _tap(tester, _inDialog(l10n.save));
    expect(fake.calls.last, contains('update st0 (grade: تالتة ثانوي'));

    await _tap(tester, find.byTooltip(l10n.guardianActions('والد الطالب')));
    await _tapText(tester, l10n.allowWhatsapp);
    await _tap(tester, _inDialog(l10n.save));
    expect(fake.calls.last, 'consent gu1 whatsapp true paper');

    await _tapText(tester, l10n.addGuardian);
    await tester.enterText(_field(l10n.fullNameLabel), 'الأم');
    await tester.enterText(_field(l10n.phoneLabel), '01200000001');
    await _tap(tester, _inDialog(l10n.save));
    expect(fake.calls.last, startsWith('guardian st0'));

    await _tapText(tester, l10n.enrollTitle);
    // Already in physics, so only chemistry is offered.
    await _tapText(tester, l10n.chooseSubject);
    expect(find.text('فيزياء · تالتة ثانوي'), findsOneWidget);
    await _tapText(tester, 'كيمياء');
    await _tap(tester, _inDialog(l10n.save));
    expect(fake.calls.last, 'enroll st0 sub2 null');

    await _tap(tester, find.byTooltip(l10n.endEnrollment));
    await _tap(tester, _inDialog(l10n.endEnrollment));
    expect(fake.calls.last, 'end en1');

    await _tap(tester, menu);
    await _tapText(tester, l10n.renewCard);
    await _tap(tester, _inDialog(l10n.renewCard));
    expect(fake.calls.last, 'renew st0');

    fake.rows = [for (final r in fake.rows) r];
    await _tapText(tester, l10n.printCard);
    await _tap(tester, _inDialog(l10n.continueAction));
    expect(fake.calls.last, 'cards 1001 1001 true null');
    expect(fake.files.printed.single.number, 1001);

    await _tap(tester, menu);
    await _tapText(tester, l10n.archiveStudent);
    await _tap(tester, _inDialog(l10n.archiveStudent));
    expect(fake.calls.last, 'archive st0');
  });

  testWidgets('staff see only what their permissions allow', (tester) async {
    final fake = FakeStudents();
    final l10n = await _open(
      tester,
      fake,
      role: AppRole.centerStaff,
      permissions: {StaffPermission.studentsRead},
    );
    expect(find.text(l10n.scanCard), findsOneWidget);
    await _tapText(tester, l10n.studentsTitle);
    expect(find.text(l10n.addStudent), findsNothing);
    expect(find.byType(PopupMenuButton<VoidCallback>), findsNothing);
    await _tapText(tester, 'طالب 1001');
    expect(find.text('01100000001'), findsOneWidget);
    expect(find.text(l10n.printCard), findsNothing);
    expect(find.text(l10n.enrollTitle), findsNothing);
    expect(find.text(l10n.addGuardian), findsNothing);
    expect(find.byType(PopupMenuButton<VoidCallback>), findsNothing);
  });

  testWidgets('staff without student permissions get no section', (
    tester,
  ) async {
    final l10n = await _open(
      tester,
      FakeStudents(),
      role: AppRole.centerStaff,
      permissions: {StaffPermission.paymentsCollect},
    );
    expect(find.text(l10n.studentsTitle), findsNothing);
    expect(find.text(l10n.scanCard), findsNothing);
  });

  testWidgets('scan: opens the student, refuses other codes, no repeats', (
    tester,
  ) async {
    final fake = FakeStudents();
    final l10n = await _open(tester, fake, route: StudentRoutes.scan);
    fake.scan('https://example.com');
    await tester.pumpAndSettle();
    expect(find.text(l10n.cardUnknown), findsOneWidget);
    expect(fake.calls, isEmpty);

    fake.failNext = const NetworkFailure();
    fake.scan('CP1.AAAA');
    await tester.pumpAndSettle();
    expect(find.text(l10n.cardUnknown), findsNothing);
    fake
      ..scan('CP1.AAAA')
      ..scan('CP1.BBBB')
      ..scan('CP1.BBBB');
    await tester.pumpAndSettle();
    expect(fake.calls, ['scan CP1.AAAA', 'scan CP1.BBBB']);
    expect(find.text(l10n.guardiansTitle), findsOneWidget);
  });

  testWidgets('cards: confirms, pages, prints, prints again', (tester) async {
    final fake = FakeStudents();
    final l10n = await _open(tester, fake, route: StudentRoutes.cards);
    await _tapText(tester, l10n.prepareCards);
    expect(fake.calls, isEmpty);
    await _tap(tester, _inDialog(l10n.continueAction));
    expect(fake.calls, [
      'cards null null true null',
      'cards null null true 1050',
    ]);
    expect(fake.files.printed, hasLength(60));
    fake.files.error = Exception('no printer');
    await _tapText(tester, l10n.printAgain);
    expect(find.text(l10n.printFailed), findsOneWidget);
    expect(find.text(l10n.printAgain), findsOneWidget);
  });

  testWidgets('import: preview, chunks, continues after a failure', (
    tester,
  ) async {
    final fake = FakeStudents();
    fake.files.file = readStudents([
      ['الاسم', 'التليفون'],
      for (var i = 0; i < 248; i++) ['طالب $i', ''],
      ['رقم متاخد', ''],
      ['طالب', '12'],
    ]);
    final l10n = await _open(tester, fake, route: StudentRoutes.import);
    await _tapText(tester, l10n.chooseFile);
    expect(find.text(l10n.importReady(249)), findsOneWidget);
    expect(find.text(l10n.importBad(1)), findsOneWidget);
    expect(find.text(l10n.importLine(251)), findsOneWidget);

    fake.failNext = const NetworkFailure();
    await _tapText(tester, l10n.importStart(249));
    expect(find.text(l10n.importProgress(0, 249)), findsNothing);
    await _tapText(tester, l10n.retry);
    expect(fake.calls, [
      'import 100 null',
      'import 100 null',
      'import 100 null',
      'import 49 null',
    ]);
    expect(find.text(l10n.importAdded(248)), findsOneWidget);
    expect(find.text(l10n.importLine(250)), findsOneWidget);
    expect(find.text(l10n.studentNumberTaken), findsOneWidget);
  });

  testWidgets('import: a bad file is explained', (tester) async {
    final fake = FakeStudents();
    fake.files.error = const NoNameColumnException();
    final l10n = await _open(tester, fake, route: StudentRoutes.import);
    await _tapText(tester, l10n.chooseFile);
    expect(find.text(l10n.fileNoNameColumn), findsOneWidget);
    fake.files.error = const FormatException();
    await _tapText(tester, l10n.chooseFile);
    expect(find.text(l10n.fileUnreadable), findsOneWidget);
  });

  testWidgets('teacher: his students, and a scan shows no phone', (
    tester,
  ) async {
    final fake = FakeStudents();
    final l10n = await _open(
      tester,
      fake,
      role: AppRole.teacher,
      route: StudentRoutes.teacher('c1'),
    );
    expect(fake.calls.first, 'teacher c1  null null');
    expect(find.text('طالب 1001'), findsOneWidget);
    await _tap(tester, find.byTooltip(l10n.scanCard));
    fake.scan('CP1.AAAA');
    await tester.pumpAndSettle();
    expect(find.text('1001 · تالتة ثانوي'), findsOneWidget);
    expect(find.textContaining('0110'), findsNothing);
  });

  testWidgets('student home: number, card and subjects', (tester) async {
    final l10n = await _open(tester, FakeStudents(), role: AppRole.student);
    expect(find.text('1001'), findsOneWidget);
    expect(find.bySemanticsLabel(l10n.myCardQr), findsOneWidget);
    expect(find.textContaining('أستاذ أحمد · مجموعة السبت'), findsOneWidget);
  });

  testWidgets('screens fit a small phone with very large text', (tester) async {
    for (final (role, route) in [
      (AppRole.centerOwner, StudentRoutes.list),
      (AppRole.centerOwner, StudentRoutes.student('st0')),
      (AppRole.centerOwner, StudentRoutes.cards),
      (AppRole.centerOwner, StudentRoutes.import),
      (AppRole.centerOwner, StudentRoutes.scan),
      (AppRole.teacher, StudentRoutes.teacher('c1')),
      (AppRole.student, null),
    ]) {
      await _open(
        tester,
        FakeStudents(),
        role: role,
        route: route,
        textScale: 2,
        size: const Size(1080, 1920),
      );
      expect(tester.takeException(), isNull, reason: '$route');
      await tester.pumpWidget(const SizedBox());
    }
  });
}
