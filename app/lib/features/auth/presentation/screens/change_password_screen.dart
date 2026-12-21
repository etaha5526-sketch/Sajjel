import 'package:centers_app/core/error/failure.dart';
import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/features/auth/domain/auth_status.dart';
import 'package:centers_app/features/auth/presentation/auth_providers.dart';
import 'package:centers_app/features/auth/presentation/widgets/auth_form.dart';
import 'package:centers_app/features/auth/presentation/widgets/new_password_fields.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

/// Change own password with the old one. When the account must change its
/// password (first login or after a reset) there is no way around this
/// screen except signing out.
class ChangePasswordScreen extends ConsumerStatefulWidget {
  const new({super.key});

  @override
  ConsumerState<ChangePasswordScreen> createState() =>
      _ChangePasswordScreenState();
}

class _ChangePasswordScreenState extends ConsumerState<ChangePasswordScreen> {
  final _form = GlobalKey<FormState>();
  final _old = TextEditingController();
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  bool _busy = false;
  Failure? _failure;

  @override
  void dispose() {
    for (final c in [_old, _password, _confirm]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy || !_form.currentState!.validate()) return;
    if (_password.text == _old.text) {
      setState(
        () => _failure = const WeakPasswordFailure(reason: 'same_as_old'),
      );
      return;
    }
    setState(() {
      _busy = true;
      _failure = null;
    });
    final forced = switch (ref.read(authStatusProvider)) {
      SignedIn(:final mustChangePassword) => mustChangePassword,
      SignedOut() => false,
    };
    final result = await ref
        .read(authRepositoryProvider)
        .changePassword(oldPassword: _old.text, newPassword: _password.text);
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (result case Err(:final failure)) _failure = failure;
    });
    if (result is Ok<void>) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(AppLocalizations.of(context).passwordChanged)),
      );
      // After a forced change go to the flavor's root (its home); after a
      // voluntary one go back to where the user came from.
      if (forced || !context.canPop()) {
        context.go('/');
      } else {
        context.pop();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final forced = switch (ref.watch(authStatusProvider)) {
      SignedIn(:final mustChangePassword) => mustChangePassword,
      SignedOut() => false,
    };
    return AuthPage(
      title: l10n.changePasswordTitle,
      leading: forced ? const SizedBox.shrink() : null,
      actions: [
        if (forced)
          TextButton(
            onPressed: () => ref.read(authRepositoryProvider).signOut(),
            child: Text(l10n.signOut),
          ),
      ],
      children: [
        if (forced) ...[
          Text(l10n.mustChangePasswordIntro),
          const SizedBox(height: 16),
        ],
        Form(
          key: _form,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              PasswordField(
                controller: _old,
                label: forced
                    ? l10n.temporaryPasswordLabel
                    : l10n.oldPasswordLabel,
                validator: AuthValidators.required(l10n),
              ),
              const SizedBox(height: 16),
              NewPasswordFields(
                password: _password,
                confirm: _confirm,
                identity: () => const [],
                onSubmitted: _submit,
              ),
              const SizedBox(height: 8),
              Text(
                l10n.changePasswordSignsOutOthers,
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 24),
              FailureText(_failure),
              SubmitButton(
                label: l10n.changePasswordAction,
                busy: _busy,
                onPressed: _submit,
              ),
            ],
          ),
        ),
      ],
    );
  }
}
