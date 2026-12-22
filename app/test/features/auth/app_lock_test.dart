import 'package:centers_app/app/public_router.dart';
import 'package:centers_app/core/config/app_flavor.dart';
import 'package:centers_app/core/security/biometrics.dart';
import 'package:centers_app/core/security/lock_store.dart';
import 'package:centers_app/core/security/platform_security.dart';
import 'package:centers_app/features/auth/domain/app_role.dart';
import 'package:centers_app/features/auth/presentation/app_lock.dart';
import 'package:centers_app/features/auth/presentation/auth_providers.dart';
import 'package:centers_app/features/auth/presentation/screens/home_screen.dart';
import 'package:centers_app/features/auth/presentation/widgets/account_menu.dart';
import 'package:centers_app/features/auth/presentation/widgets/app_gate.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_auth_repository.dart';
import '../../support/fake_security.dart';
import '../../support/pump_app.dart';

void main() {
  late DateTime now;
  late FakeBiometrics biometrics;
  late FakeLockStore store;
  late FakePlatformSecurity platform;

  setUp(() {
    now = DateTime(2027, 1, 1, 10);
    biometrics = FakeBiometrics();
    store = FakeLockStore();
    platform = FakePlatformSecurity();
  });

  Future<AppLocalizations> start(
    WidgetTester tester,
    FakeAuthRepository repo, {
    LockRecord? record,
  }) => pumpApp(
    tester,
    repo,
    publicRouterProvider,
    lockStore: store,
    platform: platform,
    biometrics: biometrics,
    overrides: [
      clockProvider.overrideWithValue(() => now),
      initialLockRecordProvider.overrideWithValue(record),
    ],
  );

  LockRecord record({
    String userId = 'u-1',
    Duration ago = Duration.zero,
    bool biometric = false,
  }) => LockRecord(
    userId: userId,
    lastActive: now.subtract(ago),
    biometric: biometric,
  );

  FakeAuthRepository owner() =>
      FakeAuthRepository(signedIn(AppRole.centerOwner));

  Future<void> idle(WidgetTester tester, Duration time) async {
    now = now.add(time);
    await tester.pump(const Duration(seconds: 16));
    await tester.pumpAndSettle();
  }

  test('limits per role', () {
    expect(idleLimitFor(AppRole.platformAdmin), const Duration(minutes: 5));
    expect(idleLimitFor(AppRole.centerOwner), const Duration(minutes: 15));
    expect(idleLimitFor(AppRole.centerStaff), const Duration(minutes: 15));
    expect(idleLimitFor(AppRole.teacher), isNull);
    expect(idleLimitFor(AppRole.student), isNull);
  });

  testWidgets('owner is locked after the limit; touches keep it open', (
    tester,
  ) async {
    final repo = owner();
    final l10n = await start(tester, repo, record: record());
    await idle(tester, const Duration(minutes: 14));
    expect(find.byType(LockScreen), findsNothing);
    await tester.tapAt(const Offset(200, 300));
    await idle(tester, const Duration(minutes: 14));
    expect(find.byType(LockScreen), findsNothing);

    await idle(tester, const Duration(minutes: 1));
    expect(find.byType(LockScreen), findsOneWidget);
    expect(find.byType(HomeScreen), findsNothing, reason: 'hidden');
    expect(find.text(l10n.unlockWithBiometrics), findsNothing);

    await tester.tap(find.text(l10n.signInAgain));
    await tester.pumpAndSettle();
    expect(repo.calls, ['signOut']);
    expect(find.byType(LockScreen), findsNothing);
    expect(find.text(l10n.studentLoginTitle), findsOneWidget);
    expect(store.record, isNull);
  });

  testWidgets('a touch after the limit locks instead of extending', (
    tester,
  ) async {
    await start(tester, owner(), record: record());
    now = now.add(const Duration(minutes: 16));
    await tester.tapAt(const Offset(200, 300));
    await tester.pumpAndSettle();
    expect(find.byType(LockScreen), findsOneWidget);
  });

  testWidgets('students are never locked', (tester) async {
    await start(tester, FakeAuthRepository(signedIn(AppRole.student)));
    await idle(tester, const Duration(days: 2));
    expect(find.byType(LockScreen), findsNothing);
  });

  group('restart', () {
    for (final (name, make, locked) in [
      ('recent activity stays open', record, false),
      (
        'old activity is locked',
        () => record(ago: const Duration(minutes: 20)),
        true,
      ),
      ('missing record is locked', () => null, true),
      ("another user's record is locked", () => record(userId: 'x'), true),
      (
        'clock set back is locked',
        () => record(ago: const Duration(hours: -3)),
        true,
      ),
    ]) {
      testWidgets(name, (tester) async {
        await start(tester, owner(), record: make());
        expect(find.byType(LockScreen), locked ? findsOneWidget : findsNothing);
      });
    }
  });

  testWidgets('biometrics: turned on with a check, then unlocks', (
    tester,
  ) async {
    final l10n = await start(tester, owner(), record: record());
    await tester.tap(find.byType(AccountMenu));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.unlockWithBiometrics));
    await tester.pumpAndSettle();
    expect(biometrics.prompts, 1);
    expect(store.record!.biometric, isTrue);

    await idle(tester, const Duration(minutes: 20));
    biometrics.succeeds = false;
    await tester.tap(find.text(l10n.unlockWithBiometrics));
    await tester.pumpAndSettle();
    expect(find.byType(LockScreen), findsOneWidget, reason: 'failed check');

    biometrics.succeeds = true;
    await tester.tap(find.text(l10n.unlockWithBiometrics));
    await tester.pumpAndSettle();
    expect(find.byType(LockScreen), findsNothing);
    expect(find.byType(HomeScreen), findsOneWidget);
  });

  testWidgets('biometrics not enrolled: says so and stays off', (tester) async {
    biometrics.enrolled = false;
    final l10n = await start(tester, owner(), record: record());
    await tester.tap(find.byType(AccountMenu));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.unlockWithBiometrics));
    await tester.pumpAndSettle();
    expect(find.text(l10n.biometricUnavailable), findsOneWidget);
    expect(biometrics.prompts, 0);
  });

  testWidgets('a session ended on the server signs out on return', (
    tester,
  ) async {
    final repo = FakeAuthRepository(signedIn(AppRole.student));
    final l10n = await start(tester, repo);
    repo.sessionEnded = true;
    [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ].forEach(tester.binding.handleAppLifecycleStateChanged);
    await tester.pumpAndSettle();
    expect(find.text(l10n.studentLoginTitle), findsOneWidget);
  });

  testWidgets('screenshots are blocked only while a password is on screen', (
    tester,
  ) async {
    final l10n = await start(tester, FakeAuthRepository());
    expect(platform.secure, isFalse);
    await tapOn(tester, find.text(l10n.studentLoginTitle));
    await tester.pumpAndSettle();
    expect(platform.secure, isTrue);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(platform.secure, isFalse);
  });

  group('rooted device', () {
    Future<AppLocalizations> gate(
      WidgetTester tester,
      AppFlavor flavor,
      AppRole role,
    ) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authRepositoryProvider.overrideWithValue(
              FakeAuthRepository(signedIn(role)),
            ),
            lockStoreProvider.overrideWithValue(store),
            initialLockRecordProvider.overrideWithValue(
              LockRecord(
                userId: 'u-1',
                lastActive: DateTime.now(),
                biometric: false,
              ),
            ),
            platformSecurityProvider.overrideWithValue(
              FakePlatformSecurity(signals: ['su_binary']),
            ),
          ],
          child: MaterialApp(
            locale: const Locale('ar'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: AppGate(
              flavor: flavor,
              enforceIntegrity: true,
              child: const Scaffold(body: Text('content')),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return await AppLocalizations.delegate.load(const Locale('ar'));
    }

    testWidgets('admin app does not open', (tester) async {
      final l10n = await gate(tester, AppFlavor.admin, AppRole.platformAdmin);
      expect(find.text(l10n.deviceBlockedTitle), findsOneWidget);
      expect(find.text('content'), findsNothing);
    });

    testWidgets('owner is warned and can continue', (tester) async {
      final l10n = await gate(tester, AppFlavor.public, AppRole.centerOwner);
      expect(find.text(l10n.deviceWarning), findsOneWidget);
      await tester.tap(find.text(l10n.understood));
      await tester.pumpAndSettle();
      expect(find.text(l10n.deviceWarning), findsNothing);
      expect(find.text('content'), findsOneWidget);
    });

    testWidgets('student is not bothered', (tester) async {
      final l10n = await gate(tester, AppFlavor.public, AppRole.student);
      expect(find.text(l10n.deviceWarning), findsNothing);
      expect(find.text('content'), findsOneWidget);
    });
  });
}
