import 'package:centers_app/features/auth/domain/auth_status.dart';

/// Paths of the sign-in flows shared by both flavors.
abstract final class AuthRoutes {
  static const welcome = '/welcome';
  static const centerLogin = '/login/center';
  static const teacherLogin = '/login/teacher';
  static const studentLogin = '/login/student';
  static const teacherSignup = '/signup/teacher';
  static const activate = '/activate';
  static const changePassword = '/change-password';
  static const home = '/home';

  /// Screens for signed-out users only.
  static const Set<String> signedOutOnly = {
    welcome,
    centerLogin,
    teacherLogin,
    studentLogin,
    teacherSignup,
    activate,
  };
}

/// Routing rule of the public flavor: signed-out users stay on the sign-in
/// screens, a forced password change comes before anything else, and
/// signed-in users never see the sign-in screens.
String? publicRedirect(AuthStatus status, String location) {
  switch (status) {
    case SignedOut():
      return AuthRoutes.signedOutOnly.contains(location)
          ? null
          : AuthRoutes.welcome;
    case SignedIn(mustChangePassword: true):
      return location == AuthRoutes.changePassword
          ? null
          : AuthRoutes.changePassword;
    case SignedIn():
      return AuthRoutes.signedOutOnly.contains(location)
          ? AuthRoutes.home
          : null;
  }
}
