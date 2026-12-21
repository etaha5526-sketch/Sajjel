import 'dart:convert';

import 'package:centers_app/core/error/failure.dart';
import 'package:centers_app/features/auth/data/function_error_mapper.dart';
import 'package:centers_app/features/auth/domain/app_role.dart';
import 'package:centers_app/features/auth/domain/auth_status.dart';
import 'package:centers_app/features/auth/domain/password_hints.dart';
import 'package:flutter_test/flutter_test.dart';

String _jwt(Map<String, Object?> claims) {
  String part(Object o) =>
      base64Url.encode(utf8.encode(jsonEncode(o))).replaceAll('=', '');
  return '${part({'alg': 'ES256'})}.${part(claims)}.sig';
}

void main() {
  group('SignedIn.fromAccessToken', () {
    test('reads role, center, forced change and AAL', () {
      final s = SignedIn.fromAccessToken(
        _jwt({
          'sub': 'u-1',
          'app_role': 'center_staff',
          'center_id': 'c-1',
          'must_change_password': true,
          'aal': 'aal1',
        }),
      )!;
      expect(s.userId, 'u-1');
      expect(s.role, AppRole.centerStaff);
      expect(s.centerId, 'c-1');
      expect(s.mustChangePassword, isTrue);
      expect(s.aal2, isFalse);
    });

    test('aal2 is detected', () {
      final s = SignedIn.fromAccessToken(
        _jwt({'sub': 'u', 'app_role': 'platform_admin', 'aal': 'aal2'}),
      )!;
      expect(s.aal2, isTrue);
      expect(s.mustChangePassword, isFalse);
    });

    test('unknown role, missing sub or malformed token → null', () {
      expect(SignedIn.fromAccessToken(_jwt({'sub': 'u'})), isNull);
      expect(SignedIn.fromAccessToken(_jwt({'app_role': 'teacher'})), isNull);
      expect(
        SignedIn.fromAccessToken(_jwt({'sub': 'u', 'app_role': 'guardian'})),
        isNull,
      );
      expect(SignedIn.fromAccessToken('not-a-jwt'), isNull);
      expect(SignedIn.fromAccessToken('a.%%%.c'), isNull);
    });
  });

  group('mapFunctionError', () {
    Map<String, Object?> env(String code, [Map<String, Object?>? details]) => {
      'error': {'code': code, 'details': ?details},
      'request_id': 'r-1',
    };

    test('maps every server code', () {
      expect(
        mapFunctionError(401, env('invalid_credentials')),
        isA<InvalidCredentialsFailure>(),
      );
      expect(
        mapFunctionError(422, env('weak_password', {'reason': 'too_common'})),
        isA<WeakPasswordFailure>().having(
          (f) => f.reason,
          'reason',
          'too_common',
        ),
      );
      expect(
        mapFunctionError(409, env('username_taken')),
        isA<UsernameTakenFailure>(),
      );
      expect(
        mapFunctionError(403, env('captcha_failed')),
        isA<CaptchaFailure>(),
      );
      expect(
        mapFunctionError(429, env('rate_limited', {'retry_after_seconds': 90})),
        isA<RateLimitedFailure>().having(
          (f) => f.retryAfter,
          'retryAfter',
          const Duration(seconds: 90),
        ),
      );
      expect(
        mapFunctionError(422, env('validation_failed')),
        isA<ValidationFailure>(),
      );
      expect(
        mapFunctionError(403, env('forbidden')),
        isA<UnauthorizedFailure>(),
      );
      expect(mapFunctionError(404, env('not_found')), isA<NotFoundFailure>());
    });

    test('falls back on status, keeps the request id for support', () {
      expect(mapFunctionError(429, null), isA<RateLimitedFailure>());
      expect(mapFunctionError(401, 'garbage'), isA<UnauthorizedFailure>());
      expect(
        mapFunctionError(500, env('internal')),
        isA<UnexpectedFailure>().having((f) => f.debugReference, 'ref', 'r-1'),
      );
    });
  });

  test('client password hints mirror the server reasons', () {
    expect(passwordProblem('short'), 'too_short');
    expect(passwordProblem('a' * 73), 'too_long');
    expect(passwordProblem('aaaaabbbb'), 'too_simple');
    expect(
      passwordProblem('Teacher.One', identity: ['teacher.one']),
      'matches_identity',
    );
    expect(passwordProblem('a-Decent-Pass-42'), isNull);
  });
}
