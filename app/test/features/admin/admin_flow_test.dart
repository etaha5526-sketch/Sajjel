import 'package:centers_app/core/security/lock_store.dart';
import 'package:centers_app/features/admin/admin_router.dart';
import 'package:centers_app/features/admin/presentation/admin_home_screen.dart';
import 'package:centers_app/features/admin/presentation/admin_mfa_screen.dart';
import 'package:centers_app/features/admin/presentation/admin_providers.dart';
import 'package:centers_app/features/auth/domain/app_role.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../support/fake_admin_repository.dart';
import '../../support/fake_auth_repository.dart';
import '../../support/pump_app.dart';

void main() {
  testWidgets('admin: login → TOTP enrollment → verify → home', (tester) async {
    final repo = FakeAuthRepository()
      ..onSignIn = signedIn(AppRole.platformAdmin);
    final l10n = await pumpApp(
      tester,
      repo,
      adminRouterProvider,
      overrides: [
        adminRepositoryProvider.overrideWithValue(FakeAdminRepository()),
        initialLockRecordProvider.overrideWithValue(null),
      ],
    );

    await tester.enterText(
      find.widgetWithText(TextFormField, l10n.usernameLabel),
      'platform.admin',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, l10n.passwordLabel),
      'whatever-pass-1',
    );
    await tapOn(tester, find.text(l10n.signIn));
    await tester.pumpAndSettle();

    expect(find.byType(AdminMfaScreen), findsOneWidget);
    expect(find.byType(QrImageView), findsOneWidget);
    expect(repo.calls, contains('enrollTotp'));

    final code = find.widgetWithText(TextFormField, l10n.mfaCodeLabel);
    await tester.enterText(code, '123');
    await tapOn(tester, find.text(l10n.mfaVerifyAction));
    await tester.pumpAndSettle();
    expect(find.text(l10n.mfaCodeRule), findsOneWidget);

    await tester.enterText(code, '123456');
    await tapOn(tester, find.text(l10n.mfaVerifyAction));
    await tester.pumpAndSettle();
    expect(repo.calls, contains('verifyTotp:f-1:123456'));
    expect(find.byType(AdminHomeScreen), findsOneWidget);
  });

  testWidgets('admin with an enrolled factor only verifies', (tester) async {
    final repo = FakeAuthRepository(signedIn(AppRole.platformAdmin))
      ..verifiedFactor = 'f-9';
    final l10n = await pumpApp(tester, repo, adminRouterProvider);
    expect(find.text(l10n.mfaVerifyIntro), findsOneWidget);
    expect(find.byType(QrImageView), findsNothing);
    expect(repo.calls, isNot(contains('enrollTotp')));
  });

  testWidgets('a non-admin account cannot use the admin app', (tester) async {
    final repo = FakeAuthRepository(signedIn(AppRole.centerOwner, aal2: true));
    final l10n = await pumpApp(tester, repo, adminRouterProvider);
    expect(find.text(l10n.notAnAdminAccount), findsOneWidget);
    expect(find.byType(AdminHomeScreen), findsNothing);
  });
}
