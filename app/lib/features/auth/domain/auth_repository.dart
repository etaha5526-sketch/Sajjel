import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/features/auth/domain/auth_status.dart';

/// Profile data shown on the home screen.
final class Profile {
  const new({required this.displayName, this.teacherCode});

  final String displayName;

  /// Permanent Teacher ID, only for teachers.
  final String? teacherCode;
}

/// A TOTP factor being enrolled: the user adds [secret]/[uri] to an
/// authenticator app, then confirms with a code.
final class TotpEnrollment {
  const new({required this.factorId, required this.secret, required this.uri});

  final String factorId;
  final String secret;
  final String uri;
}

/// Every sign-in path goes through the Edge Function wrappers (CLAUDE.md §6);
/// the app never calls the Auth password endpoint itself.
abstract interface class AuthRepository {
  AuthStatus get current;

  Stream<AuthStatus> watch();

  Future<Result<void>> signInWithUsername({
    required String username,
    required String password,
  });

  Future<Result<void>> signInStudent({
    required String centerCode,
    required int studentNumber,
    required String password,
  });

  /// Returns the new permanent Teacher ID.
  Future<Result<String>> signUpTeacher({
    required String username,
    required String password,
    required String fullName,
    required String phone,
    String? captchaToken,
  });

  Future<Result<void>> activateStudent({
    required String centerCode,
    required int studentNumber,
    required String activationCode,
    required String password,
    String? captchaToken,
  });

  /// Changes the password, signs out every other device and refreshes the
  /// session so the new claims apply.
  Future<Result<void>> changePassword({
    required String oldPassword,
    required String newPassword,
  });

  Future<Result<Profile>> myProfile();

  /// When the user asked for the account to be deleted; null if he did not.
  Future<Result<DateTime?>> deletionRequest();
  Future<Result<void>> requestDeletion({required bool wanted});

  /// Signs out this device, or every device when [everywhere] is true.
  Future<void> signOut({bool everywhere = false});

  /// Asks the server whether this session still exists and signs out here if
  /// it does not. Does nothing when offline or signed out.
  Future<void> verifySession();

  /// Id of the verified TOTP factor, or null if none is enrolled yet.
  Future<Result<String?>> verifiedTotpFactor();

  Future<Result<TotpEnrollment>> enrollTotp();

  /// Verifies a TOTP code and upgrades the session to AAL2.
  Future<Result<void>> verifyTotp({
    required String factorId,
    required String code,
  });
}
