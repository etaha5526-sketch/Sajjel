import 'package:centers_app/core/error/failure.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';

/// Friendly localized message for a [Failure]. The switch is exhaustive, so a
/// new failure type cannot ship without a message.
String failureMessage(AppLocalizations l10n, Failure failure) =>
    switch (failure) {
      NetworkFailure() => l10n.failureNetwork,
      UnauthorizedFailure() => l10n.failureUnauthorized,
      NotFoundFailure() => l10n.failureNotFound,
      ValidationFailure() => l10n.failureValidation,
      ConflictFailure() => l10n.failureConflict,
      RateLimitedFailure() => l10n.failureRateLimited,
      InvalidCredentialsFailure() => l10n.failureInvalidCredentials,
      WeakPasswordFailure(:final reason) => switch (reason) {
        'too_short' => l10n.passwordTooShort,
        'too_long' => l10n.passwordTooLong,
        'too_common' => l10n.passwordTooCommon,
        'matches_identity' => l10n.passwordMatchesIdentity,
        'too_simple' => l10n.passwordTooSimple,
        'same_as_old' => l10n.passwordSameAsOld,
        _ => l10n.failureWeakPassword,
      },
      UsernameTakenFailure() => l10n.failureUsernameTaken,
      CaptchaFailure() => l10n.failureCaptcha,
      UnexpectedFailure() => l10n.failureUnexpected,
    };
