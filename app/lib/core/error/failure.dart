/// Typed failures returned by repositories (CLAUDE.md §3).
///
/// The UI maps each case to a friendly localized message with
/// `failureMessage`; raw exceptions are never shown to users.
sealed class Failure {
  const new();
}

final class NetworkFailure extends Failure {
  const new();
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

final class UnexpectedFailure extends Failure {
  /// [debugReference] is a request/correlation id for support. Never PII.
  const new({this.debugReference});

  final String? debugReference;
}
