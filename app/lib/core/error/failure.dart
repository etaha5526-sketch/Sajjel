/// Typed failures returned by repositories (CLAUDE.md §3).
///
/// The UI maps each case to a friendly localized message with
/// `failureMessage`; raw exceptions are never shown to users.
sealed class Failure {
  const new();
}

final class NetworkFailure extends Failure {
  const new({this.notSent = false});

  /// Certain that nothing reached the server. Otherwise only the answer may
  /// have been lost.
  final bool notSent;
}

final class UnauthorizedFailure extends Failure {
  const new();
}

final class NotFoundFailure extends Failure {
  const new();
}

final class ValidationFailure extends Failure {
  const new({this.fieldErrors = const {}});

  /// Field name → stable error code (localized by the UI).
  final Map<String, String> fieldErrors;
}

final class ConflictFailure extends Failure {
  const new();
}

final class RateLimitedFailure extends Failure {
  const new({this.retryAfter});

  final Duration? retryAfter;
}

/// Wrong login, activation code or TOTP code. Deliberately says nothing about
/// which part was wrong (CLAUDE.md §6).
final class InvalidCredentialsFailure extends Failure {
  const new();
}

/// The server rejected a new password. [reason] is a stable code:
/// too_short, too_long, too_common, matches_identity, too_simple, same_as_old.
final class WeakPasswordFailure extends Failure {
  const new({this.reason});

  final String? reason;
}

final class UsernameTakenFailure extends Failure {
  const new();
}

final class CaptchaFailure extends Failure {
  const new();
}

final class UnexpectedFailure extends Failure {
  /// [debugReference] is a request/correlation id for support. Never PII.
  const new({this.debugReference});

  final String? debugReference;
}
