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
        PasswordStrengthMeter(password: password, identity: identity),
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

/// Live strength bar with a text label (never color alone).
class PasswordStrengthMeter extends StatelessWidget {
  const new({required this.password, required this.identity, super.key});

  final TextEditingController password;
  final List<String> Function() identity;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return ValueListenableBuilder(
      valueListenable: password,
      builder: (context, value, _) {
        if (value.text.isEmpty) return const SizedBox.shrink();
        final strength = passwordStrength(value.text, identity: identity());
        final (label, progress) = switch (strength) {
          PasswordStrength.weak => (l10n.strengthWeak, 1 / 3),
          PasswordStrength.fair => (l10n.strengthFair, 2 / 3),
          PasswordStrength.strong => (l10n.strengthStrong, 1.0),
        };
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(
            spacing: 12,
            children: [
              Expanded(
                child: ExcludeSemantics(
                  child: LinearProgressIndicator(
                    value: progress,
                    minHeight: 6,
                    color: strength == PasswordStrength.weak
                        ? Theme.of(context).colorScheme.error
                        : null,
                  ),
                ),
              ),
              Text(label, style: Theme.of(context).textTheme.bodySmall),
            ],
          ),
        );
      },
    );
  }
}
