import 'package:centers_app/app/public_router.dart';
import 'package:centers_app/core/error/failure.dart';
import 'package:centers_app/features/auth/domain/app_role.dart';
import 'package:centers_app/features/auth/domain/auth_repository.dart';
import 'package:centers_app/features/catalog/domain/catalog_models.dart';
import 'package:centers_app/features/centers/domain/center_models.dart';
import 'package:centers_app/features/centers/presentation/center_providers.dart';
import 'package:centers_app/features/teachers/domain/teacher_models.dart';
import 'package:centers_app/features/teachers/presentation/teacher_providers.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_auth_repository.dart';
import '../../support/fake_center.dart';
import '../../support/pump_app.dart';

Future<AppLocalizations> _open(
  WidgetTester tester,
  FakeCenter center, {
  AppRole role = AppRole.centerOwner,
  String? route,
  double textScale = 1,
}) async {
  // A tall phone, so a whole form fits.
  tester.view.physicalSize = const Size(1200, 4500);
  addTearDown(tester.view.reset);
  final l10n = await pumpApp(
    tester,
    FakeAuthRepository(signedIn(role))
      ..profile = const Profile(displayName: 'Test', teacherCode: 'ABCDEFGHJK'),
    publicRouterProvider,
    center: center,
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

Finder _inDialog(String text) => find.descendant(
  of: find.byType(AlertDialog),
  matching: find.widgetWithText(FilledButton, text),
);

Map<String, Object?> _invitation({
  String id = 'i1',
  String status = 'pending',
  String expires = '2099-01-01T00:00:00Z',
  int? share,
}) => {
  'id': id,
  'center_name': 'سنتر النور',
  'teacher_name': 'أستاذ سامي $id',
  'status': status,
  'expires_at': expires,
  'teacher_invitation_terms': share == null
      ? null
      : {'teacher_share_bp': share},
};

Agreement _agreement(int? share, String from, {String? subject}) =>
    Agreement.fromJson({
      'center_id': 'c1',
      'teacher_user_id': 't1',
      'subject_id': subject,
      'teacher_share_bp': share,
      'effective_from': from,
    });

void main() {
  test(
    'shares: subject over general, future ones not yet, null falls back',
    () {
      final list = [
        _agreement(9000, '2030-01-01'),
        _agreement(null, '2026-03-01', subject: 'b'),
        _agreement(7000, '2026-02-01', subject: 'a'),
        _agreement(4000, '2026-01-15', subject: 'b'),
        _agreement(5000, '2026-01-01'),
      ];
      expect(shareOn(list, '2026-06-01'), 5000);
      expect(shareOn(list, '2026-06-01', subjectId: 'a'), 7000);
      expect(shareOn(list, '2026-06-01', subjectId: 'b'), 5000);
      expect(shareOn(list, '2026-02-01', subjectId: 'b'), 4000);
      expect(shareOn(list, '2025-12-31'), isNull);
    },
  );

  test('even shares always total 100%', () {
    for (var n = 1; n <= 30; n++) {
      expect(evenShares(n).fold(0, (a, b) => a + b), 10000);
    }
    expect(evenShares(3), [3334, 3333, 3333]);
  });

  test('permission keys are unique and unknown ones are ignored', () {
    expect(StaffPermission.values.map((p) => p.wire).toSet(), hasLength(14));
    expect(StaffPermission.parseAll(['students.read', 'new.key']), {
      StaffPermission.studentsRead,
    });
  });

  testWidgets('home shows only the sections the user may open', (tester) async {
    final center = FakeCenter();
    final l10n = await _open(tester, center);
    expect(find.text('nour1'), findsOneWidget);
    await openMore(tester, l10n, group: l10n.groupPeople);
    await _tap(tester, find.text(l10n.groupCenter));
    for (final s in [
      l10n.subjectsTitle,
      l10n.packagesTitle,
      l10n.adminTeachers,
      l10n.staffTitle,
      l10n.settingsTitle,
    ]) {
      expect(find.text(s), findsOneWidget);
    }
    // Back leads to the first page before it leaves the app.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('nour1'), findsOneWidget);
  });

  testWidgets('staff see no owner sections and no edit buttons', (
    tester,
  ) async {
    final l10n = await _open(tester, FakeCenter(), role: AppRole.centerStaff);
    // Nothing allowed: the first and the last page only.
    expect(find.byType(NavigationDestination), findsNWidgets(2));
    await openMore(tester, l10n);
    expect(find.text(l10n.subjectsTitle), findsOneWidget);
    expect(find.text(l10n.groupPeople), findsNothing);
    expect(find.text(l10n.groupCenter), findsNothing);
    await _tap(tester, find.text(l10n.subjectsTitle));
    expect(find.text(l10n.addSubject), findsNothing);
    await _tap(tester, find.text('فيزياء · تالتة ثانوي'));
    expect(find.text(l10n.priceMonthly), findsOneWidget);
    expect(find.text(l10n.addPrice), findsNothing);
    // Western digits (CLAUDE.md §11).
    expect(find.textContaining('4:00'), findsOneWidget);
    expect(find.byTooltip(l10n.removeSlot), findsNothing);
  });

  testWidgets('settings check the limits, then save', (tester) async {
    final center = FakeCenter();
    final l10n = await _open(tester, center, route: CenterRoutes.settings);
    await tester.enterText(_field(l10n.endingSessionsLabel), '٢١');
    await _tap(tester, find.text(l10n.save));
    expect(find.text(l10n.numberRule(0, 20)), findsOneWidget);
    expect(center.calls, isEmpty);

    await tester.enterText(_field(l10n.endingSessionsLabel), '٥');
    await _tap(tester, find.text(l10n.teachersAttendanceSetting));
    await _tap(tester, find.text(l10n.save));
    expect(center.calls.single, contains('ending_alert_sessions: 5'));
    expect(
      center.calls.single,
      contains('teachers_can_record_attendance: true'),
    );
    expect(find.text(l10n.saved), findsOneWidget);
  });

  testWidgets('add staff: refusal stays open, login shown once', (
    tester,
  ) async {
    final center = FakeCenter();
    final l10n = await _open(tester, center, route: CenterRoutes.staff);
    await _tap(tester, find.text(l10n.addStaff));
    await _tap(tester, _inDialog(l10n.save));
    expect(find.text(l10n.nameTooShort), findsOneWidget);
    await tester.enterText(_field(l10n.fullNameLabel), 'علي حسن');
    await tester.enterText(_field(l10n.usernameLabel), 'Ali.Staff');
    await _tap(tester, find.text(l10n.permPaymentsCollect));
    center.failNext = const UsernameTakenFailure();
    await _tap(tester, _inDialog(l10n.save));
    expect(find.text(l10n.failureUsernameTaken), findsOneWidget);
    await _tap(tester, _inDialog(l10n.save));
    expect(center.calls, ['staff:علي حسن:ali.staff:payments.collect']);
    expect(find.text('temp-pass-5'), findsOneWidget);
    await _tap(tester, find.text(l10n.credentialsSaved));
    expect(find.text('temp-pass-5'), findsNothing);
  });

  testWidgets('staff permissions, reset and lock', (tester) async {
    final center = FakeCenter();
    final l10n = await _open(tester, center, route: CenterRoutes.staff);
    await _tap(tester, find.text('منى'));
    await _tap(
      tester,
      find.widgetWithText(CheckboxListTile, l10n.permStudentsRead),
    );
    await _tap(tester, find.text(l10n.permReportsView));
    await _tap(tester, _inDialog(l10n.save));
    expect(center.calls, ['permissions:s1:reports.view']);

    final menu = find.byTooltip(l10n.accountActions('منى'));
    await _tap(tester, menu);
    await _tap(tester, find.text(l10n.resetPassword));
    await _tap(tester, _inDialog(l10n.resetPassword));
    expect(find.text('temp-pass-6'), findsOneWidget);
    await _tap(tester, find.text(l10n.credentialsSaved));

    await _tap(tester, menu);
    await _tap(tester, find.text(l10n.disableAccount));
    center.failNext = const UnauthorizedFailure();
    await _tap(tester, _inDialog(l10n.disableAccount));
    expect(find.text(l10n.lockedByPlatform), findsOneWidget);
    expect(center.calls.last, 'reset:s1');
  });

  testWidgets('create a subject and open it', (tester) async {
    final center = FakeCenter();
    final l10n = await _open(tester, center, route: CenterRoutes.subjects);
    await _tap(tester, find.text(l10n.addSubject));
    await tester.enterText(_field(l10n.subjectNameLabel), 'فيزياء');
    await _tap(tester, find.text(l10n.noTeacherYet).last);
    await _tap(tester, find.text('أستاذ أحمد').last);
    center.failNext = const ConflictFailure();
    await _tap(tester, _inDialog(l10n.save));
    expect(find.text(l10n.subjectExists), findsOneWidget);
    await _tap(tester, _inDialog(l10n.save));
    expect(center.calls, ['subject:فيزياء:null:t1:null']);
    expect(find.text(l10n.timetableTitle), findsOneWidget);
  });

  testWidgets('subject: bundle price, group and time', (tester) async {
    final center = FakeCenter()..teacherBusy = true;
    final l10n = await _open(
      tester,
      center,
      route: CenterRoutes.subject('sub1'),
    );
    await _tap(tester, find.text(l10n.addPrice));
    await _tap(tester, find.text(l10n.priceMonthly).last);
    await _tap(tester, find.text(l10n.priceBundleModel).last);
    await tester.enterText(_field(l10n.sessionsCountLabel), '12');
    await tester.enterText(_field(l10n.tierPrice), '٢٥٠٫٥');
    await _tap(tester, _inDialog(l10n.save));

    await _tap(tester, find.text(l10n.addGroup));
    await tester.enterText(_field(l10n.groupNameLabel), 'الحد');
    await _tap(tester, _inDialog(l10n.save));

    await _tap(tester, find.text(l10n.addSlot));
    center.failNext = const ConflictFailure();
    await _tap(tester, _inDialog(l10n.save));
    expect(find.text(l10n.slotOverlaps), findsOneWidget);
    await _tap(tester, _inDialog(l10n.save));
    expect(find.text(l10n.teacherBusy), findsOneWidget);

    await _tap(tester, find.byTooltip(l10n.removeGroup));
    center.failNext = const ConflictFailure();
    await _tap(tester, _inDialog(l10n.removeGroup));
    expect(center.calls, [
      'price:sub1:session_bundle:25050:12:45',
      'group:sub1:الحد:null',
      'slot:sub1:6:16:00:120:null',
    ]);
  });

  testWidgets('package split must total 100%', (tester) async {
    final center = FakeCenter();
    final l10n = await _open(tester, center, route: CenterRoutes.packages);
    await _tap(tester, find.text(l10n.addPackage));
    await tester.enterText(_field(l10n.planNameLabel), 'باقة');
    await tester.enterText(_field(l10n.tierPrice), '500');
    await _tap(tester, _inDialog(l10n.save));
    expect(find.text(l10n.packageNeedsSubject), findsOneWidget);
    await _tap(
      tester,
      find.widgetWithText(CheckboxListTile, 'فيزياء · تالتة ثانوي'),
    );
    await _tap(tester, find.widgetWithText(CheckboxListTile, 'كيمياء'));
    expect(find.text(l10n.splitTotal('100')), findsOneWidget);
    await tester.enterText(_field(l10n.shareOf('كيمياء')), '40');
    await _tap(tester, _inDialog(l10n.save));
    expect(find.text(l10n.splitRule), findsOneWidget);
    await tester.enterText(_field(l10n.shareOf('فيزياء')), '60');
    await _tap(tester, _inDialog(l10n.save));
    expect(center.calls, ['package:باقة:50000:30:sub1=6000,sub2=4000:null']);
  });

  testWidgets('invite: unknown ID, name to confirm, share', (tester) async {
    final center = FakeCenter()..knownTeacher = null;
    final l10n = await _open(tester, center, route: CenterRoutes.teachers);
    await _tap(tester, find.text(l10n.inviteTeacher));
    await tester.enterText(_field(l10n.teacherIdLabel), 'ABCDEFGHJK');
    await _tap(tester, _inDialog(l10n.next));
    expect(find.text(l10n.failureNotFound), findsOneWidget);
    center.knownTeacher = 'أستاذ سامي';
    await _tap(tester, _inDialog(l10n.next));
    expect(find.text(l10n.inviteConfirm('أستاذ سامي')), findsOneWidget);
    await tester.enterText(_field(l10n.teacherShareLabel), '62.5');
    await _tap(tester, _inDialog(l10n.sendInvitation));
    expect(center.calls.last, 'invite:ABCDEFGHJK:6250');
    expect(find.text(l10n.invitationSent), findsOneWidget);
  });

  testWidgets('teachers: share, invitations, cancel, remove', (tester) async {
    final center = FakeCenter()
      ..agreementList = [_agreement(6000, '2026-01-01')]
      ..invitationList = [
        TeacherInvitation.fromJson(_invitation(share: 5000)),
        TeacherInvitation.fromJson(
          _invitation(id: 'i2', expires: '2020-01-01T00:00:00Z'),
        ),
        TeacherInvitation.fromJson(_invitation(id: 'i3', status: 'rejected')),
      ];
    final l10n = await _open(tester, center, route: CenterRoutes.teachers);
    expect(find.text(l10n.shareLine('60')), findsOneWidget);
    expect(find.text(l10n.invitationExpired), findsOneWidget);
    expect(find.text(l10n.invitationRejected), findsOneWidget);
    await _tap(tester, find.byTooltip(l10n.cancelInvitation));
    await _tap(tester, _inDialog(l10n.cancelInvitation));

    final menu = find.byTooltip(l10n.accountActions('أستاذ أحمد'));
    await _tap(tester, menu);
    await _tap(tester, find.text(l10n.editShare));
    await tester.enterText(_field(l10n.teacherShareLabel), '');
    await _tap(tester, _inDialog(l10n.save));
    expect(find.text(l10n.discountRule), findsOneWidget);
    await tester.enterText(_field(l10n.teacherShareLabel), '65');
    await _tap(tester, _inDialog(l10n.save));

    await _tap(tester, menu);
    await _tap(tester, find.text(l10n.removeTeacher));
    center.failNext = const ConflictFailure();
    await _tap(tester, _inDialog(l10n.removeTeacher));
    expect(find.text(l10n.teacherHasSubjects), findsOneWidget);
    expect(center.calls, ['cancelInvitation:i1', 'share:t1:6500:null']);
  });

  testWidgets('teacher accepts an invitation after seeing the share', (
    tester,
  ) async {
    final center = FakeCenter()
      ..teacherOverview = TeacherOverview(
        centers: const [],
        invitations: [TeacherInvitation.fromJson(_invitation(share: 5000))],
        changedShares: const {},
      );
    final l10n = await _open(tester, center, role: AppRole.teacher);
    expect(find.text('ABCDEFGHJK'), findsOneWidget);
    expect(find.text(l10n.shareLine('50')), findsOneWidget);
    await _tap(tester, find.text(l10n.accept));
    await _tap(tester, _inDialog(l10n.accept));
    expect(center.calls, ['respond:i1:true']);
  });

  testWidgets('teacher switches between centers', (tester) async {
    final center = FakeCenter();
    TeacherCenter one(String id, String name) => TeacherCenter(
      id: id,
      name: name,
      subjects: [Subject.fromJson(center.subjectRows.first)],
      agreements: [_agreement(5000, '2026-01-01')],
    );
    center.teacherOverview = TeacherOverview(
      centers: [one('c1', 'سنتر النور'), one('c2', 'سنتر الأمل')],
      invitations: const [],
      changedShares: const {'c2'},
      lastNoticeId: 7,
    );
    final l10n = await _open(tester, center, role: AppRole.teacher);
    expect(find.text(l10n.shareChanged('سنتر الأمل')), findsOneWidget);
    await _tap(tester, find.text(l10n.understood));
    expect(center.calls, ['read:7']);
    await openTab(tester, l10n.myCenters);
    await _tap(tester, find.text('سنتر النور'));
    expect(find.textContaining('السبت'), findsOneWidget);
    await _tap(tester, find.byTooltip(l10n.switchCenter));
    await _tap(tester, find.text('سنتر الأمل').last);
    expect(find.widgetWithText(AppBar, 'سنتر الأمل'), findsOneWidget);
  });

  testWidgets('a center the teacher left shows a clear message', (
    tester,
  ) async {
    final l10n = await _open(
      tester,
      FakeCenter(),
      role: AppRole.teacher,
      route: TeacherRoutes.center('gone'),
    );
    expect(find.text(l10n.failureNotFound), findsOneWidget);
  });

  testWidgets('screens fit a small phone with very large text', (tester) async {
    final center = FakeCenter()
      ..agreementList = [_agreement(6000, '2026-01-01')]
      ..invitationList = [TeacherInvitation.fromJson(_invitation(share: 5000))];
    for (final route in [
      CenterRoutes.settings,
      CenterRoutes.staff,
      CenterRoutes.subject('sub1'),
      CenterRoutes.packages,
      CenterRoutes.teachers,
    ]) {
      await _open(tester, center, route: route, textScale: 2);
      tester.view.physicalSize = const Size(1080, 1920);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: route);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });
}
