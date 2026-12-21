import 'package:centers_app/core/error/failure.dart';
import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/features/auth/presentation/auth_providers.dart';
import 'package:centers_app/features/auth/presentation/widgets/auth_form.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

/// Username + password sign-in for center owners, staff, teachers and the
/// platform admin. Routing after success is done by the router redirect.
class UsernameLoginScreen extends ConsumerStatefulWidget {
  const new({required this.title, this.footer, super.key});

  final String title;

  /// Optional extra actions under the form (e.g. "create teacher account").
  final Widget? footer;

  @override
  ConsumerState<UsernameLoginScreen> createState() =>
      _UsernameLoginScreenState();
}

class _UsernameLoginScreenState extends ConsumerState<UsernameLoginScreen> {
  final _form = GlobalKey<FormState>();
  final _username = TextEditingController();
  final _password = TextEditingController();
  bool _busy = false;
  Failure? _failure;

  @override
  void dispose() {
    _username.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy || !_form.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _failure = null;
    });
    final result = await ref
        .read(authRepositoryProvider)
        .signInWithUsername(username: _username.text, password: _password.text);
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (result case Err(:final failure)) {
        _failure = failure;
        _password.clear();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return AuthPage(
      title: widget.title,
      children: [
        Form(
          key: _form,
          child: AutofillGroup(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AuthTextField(
                  controller: _username,
                  label: l10n.usernameLabel,
                  textDirection: TextDirection.ltr,
                  autofillHints: const [AutofillHints.username],
                  validator: AuthValidators.required(l10n),
                ),
                const SizedBox(height: 16),
                PasswordField(
                  controller: _password,
                  label: l10n.passwordLabel,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => _submit(),
                  validator: AuthValidators.required(l10n),
                ),
                const SizedBox(height: 24),
                FailureText(_failure),
                SubmitButton(
                  label: l10n.signIn,
                  busy: _busy,
                  onPressed: _submit,
                ),
              ],
            ),
          ),
        ),
        if (widget.footer != null) ...[
          const SizedBox(height: 16),
          widget.footer!,
        ],
      ],
    );
  }
}
