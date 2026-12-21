import 'package:centers_app/core/error/failure.dart';
import 'package:centers_app/core/error/failure_message.dart';
import 'package:centers_app/features/auth/domain/password_hints.dart';
import 'package:centers_app/features/auth/presentation/widgets/auth_form.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:material_ui/material_ui.dart';

/// "New password" + "confirm" pair with the client-side policy hints.
class NewPasswordFields extends StatelessWidget {
  const new({
    required this.password,
    required this.confirm,
    required this.identity,
    required this.onSubmitted,
    super.key,
  });

  final TextEditingController password;
  final TextEditingController confirm;

  /// Values the password must not equal (username, number, phone).
  final List<String> Function() identity;
  final VoidCallback onSubmitted;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PasswordField(
          controller: password,
          label: l10n.newPasswordLabel,
          validator: (v) {
            final problem = passwordProblem(v ?? '', identity: identity());
            return problem == null
                ? null
                : failureMessage(l10n, WeakPasswordFailure(reason: problem));
          },
        ),
        const SizedBox(height: 4),
        Text(l10n.passwordRule, style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(height: 16),
        PasswordField(
          controller: confirm,
          label: l10n.confirmPasswordLabel,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => onSubmitted(),
          validator: (v) => v == password.text ? null : l10n.passwordsDontMatch,
        ),
      ],
    );
  }
}
