import 'package:centers_app/app/public_router.dart';
import 'package:centers_app/core/config/app_branding.dart';
import 'package:centers_app/core/error/failure.dart';
import 'package:centers_app/core/error/failure_message.dart';
import 'package:centers_app/core/export/table_export.dart';
import 'package:centers_app/features/auth/domain/app_role.dart';
import 'package:centers_app/features/auth/presentation/widgets/account_menu.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_attendance.dart';
import '../../support/fake_auth_repository.dart';
import '../../support/fake_center.dart';
import '../../support/pump_app.dart';

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tapOn(tester, finder);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('the privacy policy opens before signing in', (tester) async {
    final l10n = await pumpApp(
      tester,
      FakeAuthRepository(),
      publicRouterProvider,
      textScale: 2,
    );
    await _tap(tester, find.text(l10n.privacyPolicy));
    expect(find.textContaining(AppBranding.nameAr), findsWidgets);
    expect(find.textContaining('{app}'), findsNothing);
    expect(find.textContaining('# '), findsNothing);
  });

  testWidgets('asks for the account to be deleted and takes it back', (
    tester,
  ) async {
    final auth = FakeAuthRepository(signedIn(AppRole.student));
    final l10n = await pumpApp(tester, auth, publicRouterProvider);
    await _tap(tester, find.byType(AccountMenu));
    await _tap(tester, find.text(l10n.deleteAccount));
    await _tap(tester, find.text(l10n.deleteAccountAsk));
    await _tap(tester, find.text(l10n.cancel));
    expect(auth.calls, isEmpty);
    await _tap(tester, find.text(l10n.deleteAccountAsk));
    await _tap(tester, find.text(l10n.deleteAccountAsk).last);
    expect(auth.calls.last, 'requestDeletion:true');
    expect(find.text(l10n.deleteAccountAsk), findsNothing);
    await _tap(tester, find.text(l10n.deleteAccountCancel));
    expect(auth.calls.last, 'requestDeletion:false');
    expect(find.text(l10n.deleteAccountAsk), findsOneWidget);
  });

  group('copy of the center', () {
    Future<AppLocalizations> open(
      WidgetTester tester,
      FakeCenter center,
      FakeAttendance files,
    ) async {
      final l10n = await pumpApp(
        tester,
        FakeAuthRepository(signedIn(AppRole.centerOwner)),
        publicRouterProvider,
        center: center,
        attendance: files,
      );
      await openMore(
        tester,
        l10n,
        group: l10n.groupCenter,
        place: l10n.exportCenter,
      );
      return l10n;
    }

    testWidgets('collects every page of every part', (tester) async {
      final center = FakeCenter()
        ..exportPages = {
          'students': (
            rows: [
              [7, 'Mona', null, '0100', '2026-12-23T21:30:00Z', null, '=1+1'],
            ],
            next: '7',
          ),
          'students/7': (
            rows: [
              [8, 'Ali', 'G1', null, '2026-07-01T09:05:00Z', null, null],
            ],
            next: null,
          ),
          'payments': (
            rows: [
              [
                '2026-1', '2026-12-23', 7, 'Mona', 'refund', -12550, 'cash', //
                'Staff', 'mistake',
              ],
            ],
            next: null,
          ),
        };
      final files = FakeAttendance();
      final l10n = await open(tester, center, files);
      await _tap(tester, find.text(l10n.exportCenterStart));
      expect(files.exportedFiles.keys, [
        'students', 'guardians', 'subscriptions', 'payments', 'attendance', //
        'grades',
      ]);
      final students = files.exportedFiles['students']!;
      expect(students.rows, [
        ['7', 'Mona', '', '0100', '2026-12-23 23:30', '', '=1+1'],
        ['8', 'Ali', 'G1', '', '2026-07-01 12:05', '', ''],
      ]);
      expect(students.headers.length, students.rows.first.length);
      expect(files.exportedFiles['payments']!.rows.single, [
        '2026-1', '2026-12-23', '7', 'Mona', l10n.exportRefund, '-125.50', //
        l10n.methodCash, 'Staff', 'mistake',
      ]);
      expect(buildZip(files.exportedFiles).sublist(0, 2), 'PK'.codeUnits);
    });

    testWidgets('a lost connection leaves no half copy', (tester) async {
      final center = FakeCenter();
      final files = FakeAttendance();
      final l10n = await open(tester, center, files);
      center.failNext = const NetworkFailure();
      await _tap(tester, find.text(l10n.exportCenterStart));
      expect(files.exportedFiles, isEmpty);
      expect(
        find.text(failureMessage(l10n, const NetworkFailure())),
        findsOneWidget,
      );
      expect(find.text(l10n.exportCenterStart), findsOneWidget);
    });

    testWidgets('staff do not see it', (tester) async {
      final l10n = await pumpApp(
        tester,
        FakeAuthRepository(signedIn(AppRole.centerStaff)),
        publicRouterProvider,
      );
      await openTab(tester, l10n.navMore);
      expect(find.text(l10n.exportCenter), findsNothing);
    });
  });
}
