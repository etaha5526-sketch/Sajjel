import 'package:centers_app/core/error/failure.dart';

/// Maps an Edge Function error response to a typed [Failure].
///
/// The server's envelope is
/// `{"error": {"code": "...", "details": {...}}, "request_id": "..."}`.
Failure mapFunctionError(int status, Object? body) {
  final map = body is Map ? body : const <String, Object?>{};
  final error = map['error'] is Map
      ? map['error'] as Map
      : const <String, Object?>{};
  final code = error['code'] is String ? error['code'] as String : null;
  final details = error['details'] is Map
      ? error['details'] as Map
      : const <String, Object?>{};
  final requestId = map['request_id'] is String
      ? map['request_id'] as String
      : null;

  switch (code) {
    case 'invalid_credentials':
      return const InvalidCredentialsFailure();
    case 'weak_password':
      return WeakPasswordFailure(reason: details['reason'] as String?);
    case 'username_taken':
      return const UsernameTakenFailure();
    case 'captcha_failed':
      return const CaptchaFailure();
    case 'rate_limited':
      final seconds = details['retry_after_seconds'];
      return RateLimitedFailure(
        retryAfter: seconds is int ? Duration(seconds: seconds) : null,
      );
    case 'validation_failed' || 'bad_request':
      return const ValidationFailure();
    case 'unauthorized' || 'forbidden':
      return const UnauthorizedFailure();
    case 'not_found':
      return const NotFoundFailure();
    case 'conflict':
      return const ConflictFailure();
  }
  return switch (status) {
    401 || 403 => const UnauthorizedFailure(),
    404 => const NotFoundFailure(),
    409 => const ConflictFailure(),
    422 => const ValidationFailure(),
    429 => const RateLimitedFailure(),
    _ => UnexpectedFailure(debugReference: requestId),
  };
}
