import 'dart:async';

import 'package:centers_app/core/error/failure.dart';
import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/features/auth/domain/app_role.dart';
import 'package:centers_app/features/auth/domain/auth_repository.dart';
import 'package:centers_app/features/auth/domain/auth_status.dart';

SignedIn signedIn(AppRole role, {bool mustChange = false, bool aal2 = false}) =>
    SignedIn(
      userId: 'u-1',
      role: role,
      mustChangePassword: mustChange,
      aal2: aal2,
      centerId: role == AppRole.centerOwner || role == AppRole.centerStaff
          ? 'c1'
          : null,
    );

/// In-memory [AuthRepository] for widget tests. Records calls and lets each
/// test decide the outcome.
class FakeAuthRepository implements AuthRepository {
  new([AuthStatus initial = const SignedOut()]) : _status = initial;

  final _controller = StreamController<AuthStatus>.broadcast();
  AuthStatus _status;

  /// Next result of any sign-in style call; null means success.
  Failure? nextFailure;

  /// Status to emit after a successful sign-in.
  AuthStatus onSignIn = signedIn(AppRole.teacher);

  Profile profile = const Profile(displayName: 'Test User');

  /// The server ended this session (password reset, disabled account).
  bool sessionEnded = false;
  String? verifiedFactor;
  final calls = <String>[];

  void emit(AuthStatus status) {
    _status = status;
    _controller.add(status);
  }

  @override
  AuthStatus get current => _status;

  @override
  Stream<AuthStatus> watch() => _controller.stream;

  Future<Result<T>> _complete<T>(String call, T value, [AuthStatus? next]) {
    calls.add(call);
    final failure = nextFailure;
    if (failure != null) return Future.syncValue(Err(failure));
    if (next != null) emit(next);
    return Future.syncValue(Ok(value));
  }

  @override
  Future<Result<void>> signInWithUsername({
    required String username,
    required String password,
  }) => _complete('signInWithUsername:$username', null, onSignIn);

  @override
  Future<Result<void>> signInStudent({
    required String centerCode,
    required int studentNumber,
    required String password,
  }) => _complete('signInStudent:$centerCode:$studentNumber', null, onSignIn);

  @override
  Future<Result<String>> signUpTeacher({
    required String username,
    required String password,
    required String fullName,
    required String phone,
    String? captchaToken,
  }) => _complete('signUpTeacher:$username', 'ABCDEFGHJK', onSignIn);

  @override
  Future<Result<void>> activateStudent({
    required String centerCode,
    required int studentNumber,
    required String activationCode,
    required String password,
    String? captchaToken,
  }) => _complete('activateStudent:$activationCode', null, onSignIn);

  @override
  Future<Result<void>> changePassword({
    required String oldPassword,
    required String newPassword,
  }) {
    final s = _status;
    return _complete(
      'changePassword',
      null,
      s is SignedIn
          ? SignedIn(
              userId: s.userId,
              role: s.role,
              mustChangePassword: false,
              aal2: s.aal2,
              centerId: s.centerId,
            )
          : null,
    );
  }

  @override
  Future<Result<Profile>> myProfile() => Future.syncValue(Ok(profile));

  DateTime? deletionAt;

  @override
  Future<Result<DateTime?>> deletionRequest() =>
      Future.syncValue(Ok(deletionAt));

  @override
  Future<Result<void>> requestDeletion({required bool wanted}) {
    deletionAt = wanted ? DateTime.utc(2026, 12, 23, 9) : null;
    return _complete('requestDeletion:$wanted', null);
  }

  @override
  Future<void> signOut({bool everywhere = false}) async {
    calls.add(everywhere ? 'signOutEverywhere' : 'signOut');
    emit(const SignedOut());
  }

  @override
  Future<void> verifySession() async {
    if (sessionEnded) await signOut();
  }

  @override
  Future<Result<String?>> verifiedTotpFactor() =>
      Future.syncValue(Ok(verifiedFactor));

  @override
  Future<Result<TotpEnrollment>> enrollTotp() {
    calls.add('enrollTotp');
    return Future.syncValue(
      const Ok(
        TotpEnrollment(
          factorId: 'f-1',
          secret: 'JBSWY3DPEHPK3PXP',
          uri: 'otpauth://totp/test?secret=JBSWY3DPEHPK3PXP',
        ),
      ),
    );
  }

  @override
  Future<Result<void>> verifyTotp({
    required String factorId,
    required String code,
  }) {
    final s = _status;
    return _complete(
      'verifyTotp:$factorId:$code',
      null,
      s is SignedIn
          ? SignedIn(
              userId: s.userId,
              role: s.role,
              mustChangePassword: s.mustChangePassword,
              aal2: true,
            )
          : null,
    );
  }
}
