import 'dart:async';

import 'package:centers_app/core/error/failure.dart';
import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/core/supabase/supabase_gateway.dart';
import 'package:centers_app/features/auth/domain/auth_repository.dart';
import 'package:centers_app/features/auth/domain/auth_status.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// [AuthRepository] backed by the Edge Function wrappers and Supabase Auth.
class SupabaseAuthRepository implements AuthRepository {
  const new(this._gateway);

  final SupabaseGateway _gateway;

  SupabaseClient get _client => _gateway.client;

  @override
  AuthStatus get current => _statusOf(_client.auth.currentSession);

  @override
  Stream<AuthStatus> watch() =>
      _client.auth.onAuthStateChange.map((s) => _statusOf(s.session));

  static AuthStatus _statusOf(Session? session) {
    if (session == null) return const SignedOut();
    return SignedIn.fromAccessToken(session.accessToken) ?? const SignedOut();
  }

  @override
  Future<Result<void>> signInWithUsername({
    required String username,
    required String password,
  }) => _signIn('auth-login', {
    'kind': 'username',
    'username': username.trim(),
    'password': password,
  });

  @override
  Future<Result<void>> signInStudent({
    required String centerCode,
    required int studentNumber,
    required String password,
  }) => _signIn('auth-login', {
    'kind': 'student',
    'center_code': centerCode.trim(),
    'student_number': studentNumber,
    'password': password,
  });

  @override
  Future<Result<String>> signUpTeacher({
    required String username,
    required String password,
    required String fullName,
    required String phone,
    String? captchaToken,
  }) async {
    final res = await _gateway.invoke('teacher-signup', {
      'username': username.trim(),
      'password': password,
      'full_name': fullName.trim(),
      'phone': phone.trim(),
      'captcha_token': ?captchaToken,
    });
    switch (res) {
      case Err(:final failure):
        return Err(failure);
      case Ok(:final value):
        final adopted = await _adoptSession(value);
        if (adopted case Err(:final failure)) return Err(failure);
        return Ok(value['teacher_code']! as String);
    }
  }

  @override
  Future<Result<void>> activateStudent({
    required String centerCode,
    required int studentNumber,
    required String activationCode,
    required String password,
    String? captchaToken,
  }) => _signIn('student-activate', {
    'center_code': centerCode.trim(),
    'student_number': studentNumber,
    'activation_code': activationCode.trim(),
    'password': password,
    'captcha_token': ?captchaToken,
  });

  @override
  Future<Result<void>> changePassword({
    required String oldPassword,
    required String newPassword,
  }) async {
    final res = await _gateway.invoke('account-change-password', {
      'old_password': oldPassword,
      'new_password': newPassword,
    });
    if (res case Err(:final failure)) return Err(failure);
    // New claims (must_change_password=false) arrive with a refreshed token.
    return await _gateway.guard(() async {
      await _client.auth.refreshSession();
    });
  }

  @override
  Future<Result<Profile>> myProfile() => _gateway.cached(
    'profile',
    () async {
      final uid = _client.auth.currentUser?.id;
      if (uid == null) throw const AuthException('no session');
      final account = await _client
          .from('accounts')
          .select('display_name, kind')
          .eq('user_id', uid)
          .single();
      String? teacherCode;
      if (account['kind'] == 'teacher') {
        final t = await _client
            .from('teachers')
            .select('teacher_code')
            .eq('user_id', uid)
            .maybeSingle();
        teacherCode = t?['teacher_code'] as String?;
      }
      return {'name': account['display_name'], 'teacher_code': teacherCode};
    },
    (json) => Profile(
      displayName: json['name'] as String? ?? '',
      teacherCode: json['teacher_code'] as String?,
    ),
  );

  @override
  Future<Result<DateTime?>> deletionRequest() => _gateway.rpc(
    'my_deletion_request',
    parse: (at) => at == null ? null : DateTime.parse(at as String),
  );

  @override
  Future<Result<void>> requestDeletion({required bool wanted}) => _gateway.rpc(
    'request_account_deletion',
    params: {'p_wanted': wanted},
    parse: (_) {},
  );

  @override
  Future<void> signOut({bool everywhere = false}) async {
    try {
      await _client.auth.signOut(
        scope: everywhere ? SignOutScope.global : SignOutScope.local,
      );
    } on Object {
      // Offline: the local session is still cleared by signOut.
    }
  }

  @override
  Future<void> verifySession() async {
    final session = _client.auth.currentSession;
    // An expired token is refreshed by the client, which signs out by itself
    // when the refresh token was revoked.
    if (session == null || session.isExpired) return;
    try {
      await _client.auth.getUser().timeout(SupabaseGateway.timeout);
    } on AuthException catch (e) {
      const ended = {'session_not_found', 'user_not_found', 'user_banned'};
      final same =
          _client.auth.currentSession?.accessToken == session.accessToken;
      if (ended.contains(e.code) && same) await signOut();
    } on Object {
      // Offline or a server problem: keep the session.
    }
  }

  @override
  Future<Result<String?>> verifiedTotpFactor() => _gateway.guard(() async {
    final factors = await _client.auth.mfa.listFactors();
    return factors.totp.isEmpty ? null : factors.totp.first.id;
  });

  @override
  Future<Result<TotpEnrollment>> enrollTotp() => _gateway.guard(() async {
    // Drop half-finished enrollments so a new QR code can be issued.
    final user = _client.auth.currentUser;
    for (final f in user?.factors ?? const <Factor>[]) {
      if (f.status == FactorStatus.unverified) {
        await _client.auth.mfa.unenroll(f.id);
      }
    }
    final r = await _client.auth.mfa.enroll(friendlyName: 'admin-totp');
    final totp = r.totp!;
    return TotpEnrollment(factorId: r.id, secret: totp.secret, uri: totp.uri);
  });

  @override
  Future<Result<void>> verifyTotp({
    required String factorId,
    required String code,
  }) => _gateway.guard(() async {
    await _client.auth.mfa.challengeAndVerify(
      factorId: factorId,
      code: code.trim(),
    );
  });

  // ---------------------------------------------------------------- helpers

  Future<Result<void>> _signIn(String fn, Map<String, Object?> body) async {
    final res = await _gateway.invoke(fn, body);
    return switch (res) {
      Err(:final failure) => Err(failure),
      Ok(:final value) => await _adoptSession(value),
    };
  }

  /// Installs the session returned by a function into the Supabase client
  /// (persisted only in secure storage).
  Future<Result<void>> _adoptSession(Map<String, Object?> body) {
    final session = body['session'];
    if (session is! Map) {
      return Future.syncValue(const Err(UnexpectedFailure()));
    }
    return _gateway.guard(() async {
      await _client.auth.setSession(
        session['refresh_token']! as String,
        accessToken: session['access_token'] as String?,
      );
    });
  }
}
