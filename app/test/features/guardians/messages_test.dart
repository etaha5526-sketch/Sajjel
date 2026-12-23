import 'package:centers_app/app/public_router.dart';
import 'package:centers_app/core/error/failure.dart';
import 'package:centers_app/features/auth/domain/app_role.dart';
import 'package:centers_app/features/centers/domain/center_models.dart';
import 'package:centers_app/features/guardians/domain/message_models.dart';
import 'package:centers_app/features/guardians/presentation/message_providers.dart';
import 'package:centers_app/features/students/presentation/student_providers.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_auth_repository.dart';
import '../../support/fake_center.dart';
import '../../support/fake_messages.dart';
import '../../support/fake_students.dart';
import '../../support/pump_app.dart';

Future<AppLocalizations> _open(
  WidgetTester tester,
  FakeMessages messages, {
  AppRole role = AppRole.centerOwner,
  Set<StaffPermission> permissions = const {},
  FakeStudents? students,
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
    messages: messages,
    students: students,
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

Finder _inDialog(String text) => find.descendant(
  of: find.byType(AlertDialog),
  matching: find.widgetWithText(FilledButton, text),
);

void main() {
  testWidgets('one kind of message is turned off', (tester) async {
    final messages = FakeMessages();
    final l10n = await _open(tester, messages);
    await _tap(tester, find.text(l10n.guardianMessages));
    expect(find.text(l10n.whatsappOff), findsNothing);
    expect(find.text(l10n.studentsNumber(180)), findsOneWidget);
    expect(find.text('520'), findsOneWidget);

    await _tap(tester, find.text(l10n.absenceSwitch));
    expect(messages.switches, (weekly: true, absence: false, ending: true));
    expect(find.text(l10n.saved), findsOneWidget);

    messages.failNext = const NetworkFailure();
    await _tap(tester, find.text(l10n.weeklyReportSwitch));
    expect(messages.switches.weekly, isTrue);
  });

  testWidgets('says that the add-on is off, or not approved yet', (
    tester,
  ) async {
    final messages = FakeMessages()..enabled = false;
    final l10n = await _open(tester, messages, route: MessageRoutes.home);
    expect(find.text(l10n.whatsappOff), findsOneWidget);
  });

  testWidgets('texts not approved yet', (tester) async {
    final messages = FakeMessages()..ready = false;
    final l10n = await _open(tester, messages, route: MessageRoutes.home);
    expect(find.text(l10n.whatsappNotReady), findsOneWidget);
  });

  testWidgets('who has not agreed, and who stopped the messages', (
    tester,
  ) async {
    final messages = FakeMessages();
    final l10n = await _open(tester, messages, route: MessageRoutes.home);
    await _tap(tester, find.text(l10n.consentWaiting));
    expect(messages.calls.last, 'consents waiting null');
    expect(find.text('حسن أحمد'), findsOneWidget);
    expect(
      find.textContaining(l10n.guardianStopped('').split(' ').first),
      findsWidgets,
    );
    await _tap(tester, find.textContaining('علي حسن'));
    expect(find.text(l10n.studentTitle), findsOneWidget);
  });

  testWidgets('the log says why, and sends again only after a question', (
    tester,
  ) async {
    final messages = FakeMessages();
    final l10n = await _open(tester, messages, route: MessageRoutes.log);
    for (final text in [
      l10n.statusWaiting,
      l10n.statusDelivered,
      l10n.whyUnknown,
      l10n.statusFailed(l10n.whyNoWhatsapp),
      l10n.statusSkipped(l10n.whyNoConsent),
      l10n.statusFailed(l10n.whyOther('470')),
    ]) {
      expect(find.text(text), findsOneWidget);
    }
    // The third may have arrived already.
    await _tap(tester, find.byTooltip(l10n.sendAgain).first);
    expect(find.textContaining(l10n.sendAgainTwice), findsOneWidget);
    await _tap(tester, find.text(l10n.cancel));
    expect(messages.calls.any((c) => c.startsWith('retry')), isFalse);

    await _tap(tester, find.byTooltip(l10n.sendAgain).last);
    expect(find.textContaining(l10n.sendAgainTwice), findsNothing);
    await _tap(tester, _inDialog(l10n.sendAgain));
    expect(messages.calls, contains('retry 6'));
    expect(find.text(l10n.sendAgainDone), findsOneWidget);

    messages.failNext = const ConflictFailure();
    await _tap(tester, find.byTooltip(l10n.sendAgain).last);
    await _tap(tester, _inDialog(l10n.sendAgain));
    expect(find.text(l10n.sendAgainConflict), findsOneWidget);

    await _tap(tester, find.widgetWithText(ChoiceChip, l10n.messagesFailed));
    expect(messages.calls.last, 'log failed null');
  });

  testWidgets('the weekly report, for one student and with nobody to show', (
    tester,
  ) async {
    final messages = FakeMessages();
    final l10n = await _open(
      tester,
      messages,
      route: StudentRoutes.student('s1'),
    );
    await _tap(tester, find.text(l10n.weeklyPreview));
    expect(messages.calls.last, 'preview s1');
    expect(find.text(messages.text!), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
  });

  testWidgets('nothing to preview', (tester) async {
    final messages = FakeMessages()..text = null;
    final l10n = await _open(tester, messages, route: MessageRoutes.preview);
    expect(find.text(l10n.weeklyPreviewEmpty), findsOneWidget);
  });

  testWidgets('consent to calls shows only while the add-on is on', (
    tester,
  ) async {
    final students = FakeStudents();
    final l10n = await _open(
      tester,
      FakeMessages(),
      students: students,
      route: StudentRoutes.student('s1'),
    );
    expect(find.textContaining(l10n.aiCallNo), findsNothing);

    students.detail = {...students.detail, 'ai_calls': true};
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    ProviderScope.containerOf(tester.element(find.byType(Scaffold).first))
        .read(publicRouterProvider)
        .push(StudentRoutes.student('s1'))
        .ignore();
    await tester.pumpAndSettle();
    expect(find.textContaining(l10n.aiCallNo), findsWidgets);
    await _tap(tester, find.byTooltip(l10n.guardianActions('والد الطالب')));
    await _tap(tester, find.text(l10n.allowAiCall));
    await _tap(tester, _inDialog(l10n.save));
    expect(students.calls.last, contains('ai_call true paper'));
  });

  testWidgets('staff without the permission', (tester) async {
    final l10n = await _open(
      tester,
      FakeMessages(),
      role: AppRole.centerStaff,
      permissions: {StaffPermission.studentsRead},
    );
    expect(find.text(l10n.guardianMessages), findsNothing);
  });

  for (final route in [
    MessageRoutes.home,
    MessageRoutes.log,
    MessageRoutes.preview,
    MessageRoutes.consents(ConsentState.waiting),
  ]) {
    testWidgets('$route on a small phone with large text', (tester) async {
      await _open(
        tester,
        FakeMessages(),
        route: route,
        textScale: 2,
        size: const Size(960, 1920),
      );
      expect(tester.takeException(), isNull);
    });
  }
}
