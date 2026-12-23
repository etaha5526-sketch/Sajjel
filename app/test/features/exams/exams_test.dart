import 'package:centers_app/app/public_router.dart';
import 'package:centers_app/core/error/failure.dart';
import 'package:centers_app/core/export/table_export.dart';
import 'package:centers_app/features/attendance/domain/attendance_models.dart';
import 'package:centers_app/features/auth/domain/app_role.dart';
import 'package:centers_app/features/auth/domain/auth_repository.dart';
import 'package:centers_app/features/catalog/domain/catalog_models.dart';
import 'package:centers_app/features/centers/domain/center_models.dart';
import 'package:centers_app/features/exams/presentation/exam_providers.dart';
import 'package:centers_app/features/exams/presentation/progress_chart.dart';
import 'package:centers_app/features/students/domain/student_models.dart';
import 'package:centers_app/features/teachers/domain/teacher_models.dart';
import 'package:centers_app/features/teachers/presentation/teacher_providers.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_attendance.dart';
import '../../support/fake_auth_repository.dart';
import '../../support/fake_center.dart';
import '../../support/fake_exams.dart';
import '../../support/fake_students.dart';
import '../../support/pump_app.dart';

Future<AppLocalizations> _open(
  WidgetTester tester,
  FakeExams exams, {
  AppRole role = AppRole.teacher,
  Set<StaffPermission> permissions = const {},
  FakeAttendance? files,
  FakeStudents? students,
  String? route,
  double textScale = 1,
  Size size = const Size(1200, 9000),
}) async {
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  final center = FakeCenter()..myPermissions = permissions;
  if (role == AppRole.teacher) {
    center.teacherOverview = TeacherOverview(
      centers: [
        TeacherCenter(
          id: 'c1',
          name: 'سنتر النور',
          subjects: [for (final s in center.subjectRows) Subject.fromJson(s)],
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
    students: students,
    attendance: files,
    exams: exams,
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

Finder _field(String label) => find.widgetWithText(TextField, label);

Finder _inDialog(String text) => find.descendant(
  of: find.byType(AlertDialog),
  matching: find.widgetWithText(FilledButton, text),
);

Iterable<String> _saves(FakeExams fake) =>
    fake.calls.where((c) => c.startsWith('grades'));

void main() {
  final sheet = ExamRoutes.exam('e1');

  testWidgets('teacher: list, a new exam, straight to its grades', (
    tester,
  ) async {
    final fake = FakeExams();
    final l10n = await _open(
      tester,
      fake,
      route: TeacherRoutes.center('c1'),
      size: const Size(1200, 2400),
    );
    await _tap(tester, find.text(l10n.examsSection));
    expect(fake.calls, ['exams c1 null null']);
    expect(find.textContaining(l10n.examNotPublished), findsOneWidget);
    expect(find.textContaining(l10n.gradedLine('3', '17.33')), findsAtLeast(1));

    await _tap(tester, find.text(l10n.newExam));
    await _tap(tester, _inDialog(l10n.save));
    expect(find.text(l10n.examTitleRule), findsOneWidget);
    expect(find.text(l10n.maxScoreRule), findsOneWidget);
    await _tap(tester, find.byType(DropdownButtonFormField<String>));
    await _tap(tester, find.text('كيمياء').last);
    await tester.enterText(_field(l10n.examTitleLabel), ' امتحان شهر ');
    await tester.enterText(_field(l10n.maxScoreLabel), '٥٠');
    fake.failNext = const NetworkFailure();
    await _tap(tester, _inDialog(l10n.save));
    expect(find.text(l10n.failureNetwork), findsOneWidget);
    await _tap(tester, _inDialog(l10n.save));
    expect(fake.calls.where((c) => c.startsWith('save')).toSet(), {
      'save sub2 null امتحان شهر 50 ${centerToday()}',
    });
    // The new exam opens at once.
    expect(fake.calls.last, startsWith('sheet '));
    expect(find.text(l10n.recordGrade), findsOneWidget);
  });

  testWidgets('typing: number, grade, next student, one request', (
    tester,
  ) async {
    final fake = FakeExams();
    final l10n = await _open(tester, fake, route: sheet);
    final number = _field(l10n.studentNumberLabel);
    final score = _field(l10n.scoreLabel);

    await tester.enterText(number, '7');
    await tester.testTextInput.receiveAction(TextInputAction.next);
    await tester.pump();
    expect(find.text(l10n.examNumberUnknown), findsOneWidget);

    await tester.enterText(number, '1010');
    await tester.pump();
    expect(find.text('طالب 1010'), findsNWidgets(2));
    await tester.testTextInput.receiveAction(TextInputAction.next);
    await tester.pump();
    expect(tester.widget<TextField>(score).focusNode!.hasFocus, isTrue);
    await tester.enterText(score, '21');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(find.text(l10n.scoreRule('20')), findsOneWidget);
    await tester.enterText(score, '17.5');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    // Back on an empty number, nothing to tap.
    expect(tester.widget<TextField>(number).focusNode!.hasFocus, isTrue);
    expect(tester.widget<TextField>(number).controller!.text, isEmpty);
    expect(find.text(l10n.gradesUnsaved('1')), findsOneWidget);

    await tester.enterText(number, '1011');
    await tester.pump();
    await tester.tap(find.widgetWithText(OutlinedButton, l10n.didNotSit));
    await tester.pump();
    // The same grade again is nothing to save.
    await tester.enterText(number, '1001');
    await tester.pump();
    expect(
      find.text('طالب 1001 · ${l10n.alreadyScored('15')}'),
      findsOneWidget,
    );
    await tester.enterText(score, '15');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle(const Duration(seconds: 1));
    expect(_saves(fake), ['grades st9=17.5,st10=absent null']);
    expect(find.text(l10n.gradesSaved), findsOneWidget);
    // Ranks and totals follow without loading again.
    expect(fake.calls.where((c) => c.startsWith('sheet')), hasLength(1));
    expect(find.text('1002 · ${l10n.rankTied('1')}'), findsOneWidget);
    expect(find.text('1010 · ${l10n.rankLine('3')}'), findsOneWidget);
    expect(
      find.textContaining(l10n.examTotals('4', '1', '55')),
      findsOneWidget,
    );

    await _tap(tester, find.text(l10n.onlyWithoutGrade));
    expect(find.text('طالب 1010'), findsNothing);
  });

  testWidgets('leaving with unsaved grades warns', (tester) async {
    final fake = FakeExams();
    final l10n = await _open(tester, fake, route: sheet);
    await tester.enterText(_field(l10n.studentNumberLabel), '1010');
    await tester.pump();
    await tester.enterText(_field(l10n.scoreLabel), '9');
    fake.failNext = const NetworkFailure();
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(
      find.text(l10n.gradesFailed('1', l10n.failureNetwork)),
      findsOneWidget,
    );
    fake.failNext = const NetworkFailure();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text(l10n.leaveUnsavedBody('1')), findsOneWidget);
    await _tap(tester, find.text(l10n.cancel));
    // Now it works: he leaves without a question.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text(l10n.leaveUnsavedTitle), findsNothing);
    expect(find.text(l10n.gradesSaved), findsNothing);
    expect(_saves(fake).last, 'grades st9=9 null');
  });

  testWidgets('a refused grade is named', (tester) async {
    final fake = FakeExams()..refusedStudent = 'st9';
    final l10n = await _open(tester, fake, route: sheet);
    for (final n in ['1010', '1012']) {
      await tester.enterText(_field(l10n.studentNumberLabel), n);
      await tester.pump();
      await tester.enterText(_field(l10n.scoreLabel), '9');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
    }
    await tester.pumpAndSettle(const Duration(seconds: 1));
    expect(_saves(fake), ['grades st11=9 null']);
    expect(
      find.text(l10n.gradeRefused('طالب 1010', l10n.gradeRefusedReason)),
      findsOneWidget,
    );
  });

  testWidgets('card: the grade right after the scan', (tester) async {
    final fake = FakeExams();
    final students = FakeStudents();
    final l10n = await _open(tester, fake, students: students, route: sheet);
    await _tap(tester, find.text(l10n.scanGrades));
    students.scan('${StudentCard.qrPrefix}AAAAAAAAAAAAAAAA');
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    await tester.enterText(find.byType(TextFormField), '12');
    await _tap(tester, _inDialog(l10n.recordGrade));
    await tester.pumpAndSettle(const Duration(seconds: 1));
    expect(_saves(fake), hasLength(1));
    expect(_saves(fake).single, contains('=12 null'));

    fake.students = [];
  });

  testWidgets('publishing, then a change needs a reason', (tester) async {
    final fake = FakeExams();
    final l10n = await _open(tester, fake, route: sheet);
    await _tap(tester, find.text(l10n.publishExam));
    expect(find.textContaining(l10n.publishExamLeft('57')), findsOneWidget);
    await _tap(tester, _inDialog(l10n.publishExam));
    expect(fake.calls, contains('publish e1'));
    expect(find.textContaining(l10n.examPublished), findsOneWidget);
    expect(find.text(l10n.publishExam), findsNothing);

    // Typed: asks for the reason of the grade already typed.
    await tester.enterText(_field(l10n.studentNumberLabel), '1001');
    await tester.pump();
    await tester.enterText(_field(l10n.scoreLabel), '16');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.text(l10n.gradePublishedNote), findsOneWidget);
    await _tap(tester, _inDialog(l10n.recordGrade));
    expect(find.text(l10n.reasonRule), findsOneWidget);
    await tester.enterText(_field(l10n.reasonLabel), 'خطأ في الجمع');
    await _tap(tester, _inDialog(l10n.recordGrade));
    expect(_saves(fake), ['grades st0=16 خطأ في الجمع']);

    // From the list: history, and removing with a reason.
    await _tap(tester, find.text('طالب 1003'));
    await _tap(tester, find.text(l10n.gradeHistory));
    expect(find.text(l10n.gradeFromTo('12', '18.5')), findsOneWidget);
    expect(find.textContaining('خطأ في الجمع'), findsOneWidget);
    await _tap(tester, find.byType(TextButton).last);
    await _tap(tester, find.text('طالب 1003'));
    await _tap(tester, find.text(l10n.removeGrade));
    await tester.enterText(_field(l10n.reasonLabel), 'طالب تاني');
    await _tap(tester, _inDialog(l10n.removeGrade));
    expect(_saves(fake).last, 'grades st2=x طالب تاني');
  });

  testWidgets('editing and deleting an exam', (tester) async {
    final files = FakeAttendance();
    final fake = FakeExams()..published = true;
    final l10n = await _open(tester, fake, files: files, route: sheet);
    await _tap(tester, find.byType(PopupMenuButton<VoidCallback>));
    await _tap(tester, find.text(l10n.editExam));
    expect(find.text(l10n.maxScoreLocked), findsOneWidget);
    expect(_field(l10n.maxScoreLabel), findsNothing);
    await _tap(tester, _inDialog(l10n.save));
    expect(
      fake.calls,
      contains('save sub1 null امتحان الباب الأول 20 2026-12-20'),
    );

    await _tap(tester, find.byTooltip(l10n.exportFile));
    await _tap(tester, find.text(l10n.exportPdf));
    final (table, format) = files.exported.single;
    expect(format, ExportFormat.pdf);
    expect(table.rows.take(4), [
      ['1001', 'طالب 1001', '15', '3'],
      ['1002', 'طالب 1002', '18.5', '1'],
      ['1003', 'طالب 1003', '18.5', '1'],
      ['1004', 'طالب 1004', l10n.noGradeYet, ''],
    ]);

    await _tap(tester, find.byType(PopupMenuButton<VoidCallback>));
    await _tap(tester, find.text(l10n.deleteExam));
    expect(
      find.text(l10n.deleteExamBody('امتحان الباب الأول', '3')),
      findsOneWidget,
    );
    await _tap(tester, _inDialog(l10n.deleteExam));
    expect(fake.calls, contains('delete e1'));
    expect(find.text(l10n.examDeleted), findsOneWidget);
  });

  testWidgets('the center only reads', (tester) async {
    final fake = FakeExams()..canEdit = false;
    final l10n = await _open(
      tester,
      fake,
      role: AppRole.centerStaff,
      permissions: {StaffPermission.examsManage},
      size: const Size(1200, 5000),
    );
    await _tap(tester, find.text(l10n.examsSection));
    expect(find.text(l10n.newExam), findsNothing);
    await _tap(tester, find.text('امتحان 1'));
    expect(find.text(l10n.recordGrade), findsNothing);
    expect(find.text(l10n.publishExam), findsNothing);
    expect(find.byType(PopupMenuButton<VoidCallback>), findsNothing);
    await _tap(tester, find.text('طالب 1001'));
    expect(find.text(l10n.editGrade), findsNothing);
    await _tap(tester, find.text(l10n.studentGrades));
    // Notes are not part of reading exams.
    expect(find.text(l10n.teacherNotes), findsNothing);
    expect(fake.calls, isNot(contains('notes st0')));
    expect(find.byType(ProgressChart), findsOneWidget);
  });

  testWidgets('staff without the permission see no exams', (tester) async {
    final l10n = await _open(
      tester,
      FakeExams(),
      role: AppRole.centerStaff,
      permissions: {StaffPermission.studentsRead},
    );
    expect(find.text(l10n.examsSection), findsNothing);
    await openMore(tester, l10n);
    expect(find.text(l10n.examsSection), findsNothing);
  });

  testWidgets('before the exam day nothing can be entered', (tester) async {
    final l10n = await _open(
      tester,
      FakeExams()..canGrade = false,
      route: sheet,
    );
    expect(find.text(l10n.examNotHeld), findsOneWidget);
    expect(find.text(l10n.recordGrade), findsNothing);
  });

  testWidgets('teacher: progress of a student and notes', (tester) async {
    final fake = FakeExams();
    final l10n = await _open(tester, fake, route: ExamRoutes.student('st0'));
    // One subject at a time, the latest first.
    expect(find.text('امتحان 4'), findsOneWidget);
    expect(find.text('امتحان 5'), findsNothing);
    expect(find.text(l10n.betterThanLast('15%')), findsOneWidget);
    expect(find.text('18 / 20'), findsOneWidget);
    expect(find.text(l10n.didNotSit), findsOneWidget);
    expect(
      find.textContaining(l10n.examAverageLine('13.25')),
      findsNWidgets(4),
    );
    expect(find.text(l10n.averageLegend), findsOneWidget);
    var chart = tester.widget<LineChart>(find.byType(LineChart));
    expect(chart.data.lineBarsData, hasLength(2));
    // Oldest first; the exam he missed is not a zero.
    expect(chart.data.lineBarsData.last.spots.map((s) => s.y), [42.5, 75, 90]);
    await _tap(tester, find.widgetWithText(FilterChip, 'كيمياء'));
    expect(find.byType(LineChart), findsNothing);
    expect(find.text('10 / 20'), findsOneWidget);
    await _tap(tester, find.widgetWithText(FilterChip, 'فيزياء'));

    await _tap(tester, find.text(l10n.addNote));
    expect(find.text(l10n.noteCenterSees), findsOneWidget);
    await tester.enterText(_field(l10n.noteLabel), 'شاطر');
    await _tap(tester, find.text(l10n.noteToStudent));
    await _tap(tester, _inDialog(l10n.save));
    expect(
      fake.calls,
      contains('note st0 sub1 شاطر student:true guardian:false'),
    );
    expect(find.textContaining(l10n.noteInReport), findsOneWidget);
    await _tap(tester, find.byType(PopupMenuButton<VoidCallback>));
    await _tap(tester, find.text(l10n.deleteNote));
    await _tap(tester, _inDialog(l10n.deleteNote));
    expect(fake.calls, contains('deleteNote n1'));
    expect(find.text(l10n.noNotes), findsOneWidget);
    chart = tester.widget(find.byType(LineChart));
    expect(chart.data.maxY, 100);
  });

  testWidgets('student: his grade and rank, nothing about others', (
    tester,
  ) async {
    final fake = FakeExams()..noteRows = [];
    final l10n = await _open(tester, fake, role: AppRole.student);
    await openTab(tester, l10n.navGrades);
    expect(fake.calls, contains('student null'));
    expect(find.text('امتحان 4'), findsNothing);
    expect(find.textContaining(l10n.rankTied('3')), findsOneWidget);
    expect(find.textContaining(l10n.rankLine('3')), findsWidgets);
    expect(find.textContaining('13.25'), findsNothing);
    expect(find.text(l10n.averageLegend), findsNothing);
    expect(
      tester.widget<LineChart>(find.byType(LineChart)).data.lineBarsData.length,
      1,
    );
    expect(find.text(l10n.teacherNotes), findsNothing);
    expect(find.text(l10n.addNote), findsNothing);
  });

  testWidgets('report: subject, teacher, file', (tester) async {
    final files = FakeAttendance();
    final fake = FakeExams();
    final l10n = await _open(
      tester,
      fake,
      role: AppRole.centerOwner,
      files: files,
      route: ExamRoutes.report('c1'),
    );
    final month = Month.of(centerToday());
    expect(fake.calls, ['report c1 ${month.first} ${month.last} null null']);
    expect(find.text('امتحان 1 · 72.5%'), findsOneWidget);
    expect(find.textContaining(l10n.reportRange('95%', '40.5%')), findsOne);
    expect(find.text(l10n.reportFirst('40')), findsOneWidget);
    expect(find.text('طالب 1002 · 94%'), findsOneWidget);
    await _tap(tester, find.byType(FilterChip).first);
    expect(fake.calls.last, endsWith('sub1 null'));
    await _tap(tester, find.byTooltip(l10n.previousMonth));
    expect(fake.calls.last, contains(month.plus(-1).first));
    await _tap(tester, find.byTooltip(l10n.exportFile));
    await _tap(tester, find.text(l10n.exportCsv));
    expect(files.exported.single.$1.rows.first, [
      '1001',
      'طالب 1001',
      '2',
      '1',
      '95%',
    ]);
  });

  for (final (name, role, route) in [
    ('list', AppRole.teacher, ExamRoutes.center('c1')),
    ('sheet', AppRole.teacher, sheet),
    ('progress', AppRole.teacher, ExamRoutes.student('st0')),
    ('mine', AppRole.student, ExamRoutes.mine),
    ('report', AppRole.centerOwner, ExamRoutes.report('c1')),
  ]) {
    testWidgets('$name fits a small phone with large text', (tester) async {
      tester.view.devicePixelRatio = 1;
      await _open(
        tester,
        FakeExams(),
        role: role,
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
