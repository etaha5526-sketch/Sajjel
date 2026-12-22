import 'package:centers_app/app/public_router.dart';
import 'package:centers_app/core/error/failure.dart';
import 'package:centers_app/core/error/failure_message.dart';
import 'package:centers_app/features/auth/domain/app_role.dart';
import 'package:centers_app/features/auth/domain/auth_repository.dart';
import 'package:centers_app/features/auth/presentation/screens/change_password_screen.dart';
import 'package:centers_app/features/auth/presentation/screens/home_screen.dart';
import 'package:centers_app/features/auth/presentation/widgets/account_menu.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_auth_repository.dart';
import '../../support/pump_app.dart';

Finder _field(String label) => find.widgetWithText(TextFormField, label);

void main() {
  testWidgets('student login: wrong details show one generic message', (
    tester,
  ) async {
    final repo = FakeAuthRepository()
      ..nextFailure = const InvalidCredentialsFailure();
    final l10n = await pumpApp(tester, repo, publicRouterProvider);

    await tapOn(tester, find.text(l10n.studentLoginTitle));
    await tester.pumpAndSettle();
    await tapOn(tester, find.text(l10n.signIn));
    await tester.pumpAndSettle();
    expect(find.text(l10n.fieldRequired), findsNWidgets(3));
    expect(repo.calls, isEmpty, reason: 'nothing is sent with empty fields');

    await tester.enterText(_field(l10n.centerCodeLabel), 'abc123');
    await tester.enterText(_field(l10n.studentNumberLabel), '1001');
    await tester.enterText(_field(l10n.passwordLabel), 'whatever-123');
    await tapOn(tester, find.text(l10n.signIn));
    await tester.pumpAndSettle();

    expect(repo.calls, ['signInStudent:abc123:1001']);
    expect(
      find.text(failureMessage(l10n, const InvalidCredentialsFailure())),
      findsOneWidget,
    );
    final password = tester.widget<TextFormField>(_field(l10n.passwordLabel));
    expect(password.controller!.text, isEmpty, reason: 'password cleared');
  });

  testWidgets('owner first login is forced to change password, then home', (
    tester,
  ) async {
    final repo = FakeAuthRepository()
      ..onSignIn = signedIn(AppRole.centerOwner, mustChange: true)
      ..profile = const Profile(displayName: 'Owner One');
    final l10n = await pumpApp(tester, repo, publicRouterProvider);

    await tapOn(tester, find.text(l10n.centerLoginTitle));
    await tester.pumpAndSettle();
    await tester.enterText(_field(l10n.usernameLabel), 'owner.one');
    await tester.enterText(_field(l10n.passwordLabel), 'Temp-pass-123');
    await tapOn(tester, find.text(l10n.signIn));
    await tester.pumpAndSettle();

    expect(find.byType(ChangePasswordScreen), findsOneWidget);
    expect(find.text(l10n.mustChangePasswordIntro), findsOneWidget);
    expect(find.byType(BackButton), findsNothing, reason: 'no way around');

    await tester.enterText(
      _field(l10n.temporaryPasswordLabel),
      'Temp-pass-123',
    );
    await tester.enterText(_field(l10n.newPasswordLabel), 'Temp-pass-123');
    await tester.enterText(_field(l10n.confirmPasswordLabel), 'Temp-pass-123');
    await tapOn(tester, find.text(l10n.changePasswordAction));
    await tester.pumpAndSettle();
    expect(find.text(l10n.passwordSameAsOld), findsOneWidget);
    expect(repo.calls, isNot(contains('changePassword')));

    await tester.enterText(_field(l10n.newPasswordLabel), 'Brand-new-pass-9');
    await tester.enterText(
      _field(l10n.confirmPasswordLabel),
      'Brand-new-pass-9',
    );
    await tapOn(tester, find.text(l10n.changePasswordAction));
    await tester.pumpAndSettle();

    expect(repo.calls, contains('changePassword'));
    expect(find.byType(HomeScreen), findsOneWidget);
    expect(find.text(l10n.helloName('Owner One')), findsOneWidget);
  });

  testWidgets('teacher signup lands on home with the Teacher ID', (
    tester,
  ) async {
    final repo = FakeAuthRepository()
      ..profile = const Profile(
        displayName: 'Teacher One',
        teacherCode: 'ABCDEFGHJK',
      );
    final l10n = await pumpApp(tester, repo, publicRouterProvider);

    await tapOn(tester, find.text(l10n.teacherSignupTitle));
    await tester.pumpAndSettle();
    await tester.enterText(_field(l10n.fullNameLabel), 'Teacher One');
    await tester.enterText(_field(l10n.phoneLabel), '01011112222');
    await tester.enterText(_field(l10n.usernameLabel), 'Teacher.One');
    await tester.enterText(_field(l10n.newPasswordLabel), '01011112222');
    await tester.enterText(_field(l10n.confirmPasswordLabel), '01011112222');
    await tapOn(tester, find.text(l10n.createAccount));
    await tester.pumpAndSettle();
    expect(find.text(l10n.passwordMatchesIdentity), findsOneWidget);
    expect(repo.calls, isEmpty);

    await tester.enterText(_field(l10n.newPasswordLabel), 'Good-teach-pass-1');
    await tester.enterText(
      _field(l10n.confirmPasswordLabel),
      'Good-teach-pass-1',
    );
    await tapOn(tester, find.text(l10n.createAccount));
    await tester.pumpAndSettle();

    expect(repo.calls, ['signUpTeacher:teacher.one']);
    expect(find.text('ABCDEFGHJK'), findsOneWidget);
    expect(find.text(l10n.teacherIdLabel), findsOneWidget);
  });

  testWidgets('teacher signup shows a taken username', (tester) async {
    final repo = FakeAuthRepository()
      ..nextFailure = const UsernameTakenFailure();
    final l10n = await pumpApp(tester, repo, publicRouterProvider);
    await tapOn(tester, find.text(l10n.teacherSignupTitle));
    await tester.pumpAndSettle();
    await tester.enterText(_field(l10n.fullNameLabel), 'Teacher One');
    await tester.enterText(_field(l10n.phoneLabel), '01011112222');
    await tester.enterText(_field(l10n.usernameLabel), 'teacher.one');
    await tester.enterText(_field(l10n.newPasswordLabel), 'Good-teach-pass-1');
    await tester.enterText(
      _field(l10n.confirmPasswordLabel),
      'Good-teach-pass-1',
    );
    await tapOn(tester, find.text(l10n.createAccount));
    await tester.pumpAndSettle();
    expect(find.text(l10n.failureUsernameTaken), findsOneWidget);
  });

  testWidgets('student activation sends the one-time code', (tester) async {
    final repo = FakeAuthRepository()..onSignIn = signedIn(AppRole.student);
    final l10n = await pumpApp(tester, repo, publicRouterProvider);
    await tapOn(tester, find.text(l10n.firstTimeActivate));
    await tester.pumpAndSettle();
    await tester.enterText(_field(l10n.centerCodeLabel), 'abc123');
    await tester.enterText(_field(l10n.studentNumberLabel), '1001');
    await tester.enterText(_field(l10n.activationCodeLabel), 'ABCD-EFGH');
    await tester.enterText(_field(l10n.newPasswordLabel), 'Student-pass-77');
    await tester.enterText(_field(l10n.confirmPasswordLabel), 'Student-pass-7');
    await tapOn(tester, find.text(l10n.activateAction));
    await tester.pumpAndSettle();
    expect(find.text(l10n.passwordsDontMatch), findsOneWidget);

    await tester.enterText(
      _field(l10n.confirmPasswordLabel),
      'Student-pass-77',
    );
    await tapOn(tester, find.text(l10n.activateAction));
    await tester.pumpAndSettle();
    expect(repo.calls, ['activateStudent:ABCD-EFGH']);
    expect(find.byType(HomeScreen), findsOneWidget);
  });

  testWidgets('password fields hide text and block suggestions and copy', (
    tester,
  ) async {
    final l10n = await pumpApp(
      tester,
      FakeAuthRepository(),
      publicRouterProvider,
    );
    await tapOn(tester, find.text(l10n.studentLoginTitle));
    await tester.pumpAndSettle();
    final field = tester.widget<TextField>(
      find.descendant(
        of: _field(l10n.passwordLabel),
        matching: find.byType(TextField),
      ),
    );
    expect(field.obscureText, isTrue);
    expect(field.enableSuggestions, isFalse);
    expect(field.autocorrect, isFalse);
    expect(field.enableInteractiveSelection, isFalse);
  });

  testWidgets('sign out from all devices', (tester) async {
    final repo = FakeAuthRepository(signedIn(AppRole.student));
    final l10n = await pumpApp(tester, repo, publicRouterProvider);
    await tapOn(tester, find.byType(AccountMenu));
    await tester.pumpAndSettle();
    await tapOn(tester, find.text(l10n.signOutEverywhere));
    await tester.pumpAndSettle();
    expect(repo.calls, ['signOutEverywhere']);
    expect(find.text(l10n.studentLoginTitle), findsOneWidget);
  });
}
