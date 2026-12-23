import 'package:centers_app/features/admin/admin_router.dart';
import 'package:centers_app/features/auth/domain/app_role.dart';
import 'package:centers_app/features/auth/domain/auth_status.dart';
import 'package:centers_app/features/auth/presentation/auth_routes.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_auth_repository.dart';

void main() {
  group('publicRedirect', () {
    test('signed out: only sign-in screens', () {
      const out = SignedOut();
      for (final r in AuthRoutes.signedOutOnly) {
        expect(publicRedirect(out, r), isNull, reason: r);
      }
      for (final r in AuthRoutes.open) {
        expect(publicRedirect(out, r), isNull, reason: r);
      }
      expect(publicRedirect(out, AuthRoutes.home), AuthRoutes.welcome);
      expect(
        publicRedirect(out, AuthRoutes.changePassword),
        AuthRoutes.welcome,
      );
    });

    test('forced password change comes first', () {
      final s = signedIn(AppRole.centerOwner, mustChange: true);
      expect(publicRedirect(s, AuthRoutes.home), AuthRoutes.changePassword);
      expect(publicRedirect(s, AuthRoutes.welcome), AuthRoutes.changePassword);
      expect(publicRedirect(s, AuthRoutes.changePassword), isNull);
    });

    test('signed in never sees sign-in screens', () {
      final s = signedIn(AppRole.student);
      expect(publicRedirect(s, AuthRoutes.studentLogin), AuthRoutes.home);
      expect(publicRedirect(s, AuthRoutes.home), isNull);
      expect(publicRedirect(s, AuthRoutes.changePassword), isNull);
    });
  });

  group('adminRedirect', () {
    test('signed out → login', () {
      expect(
        adminRedirect(const SignedOut(), AdminRoutes.home),
        AdminRoutes.login,
      );
      expect(adminRedirect(const SignedOut(), AdminRoutes.login), isNull);
    });

    test('non-admin accounts are stopped, even with AAL2', () {
      for (final role in AppRole.values.where(
        (r) => r != AppRole.platformAdmin,
      )) {
        expect(
          adminRedirect(signedIn(role, aal2: true), AdminRoutes.home),
          AdminRoutes.notAdmin,
          reason: role.name,
        );
      }
    });

    test('admin needs TOTP (AAL2) before the home screen', () {
      final aal1 = signedIn(AppRole.platformAdmin);
      expect(adminRedirect(aal1, AdminRoutes.home), AdminRoutes.mfa);
      expect(adminRedirect(aal1, AdminRoutes.mfa), isNull);
      final aal2 = signedIn(AppRole.platformAdmin, aal2: true);
      expect(adminRedirect(aal2, AdminRoutes.home), isNull);
      expect(adminRedirect(aal2, AdminRoutes.mfa), AdminRoutes.home);
      expect(adminRedirect(aal2, AdminRoutes.login), AdminRoutes.home);
    });

    test('forced password change before MFA', () {
      final s = signedIn(AppRole.platformAdmin, mustChange: true);
      expect(adminRedirect(s, AdminRoutes.home), AuthRoutes.changePassword);
    });
  });
}
