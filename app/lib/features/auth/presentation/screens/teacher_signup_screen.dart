import 'package:centers_app/core/error/failure.dart';
import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/features/auth/presentation/auth_providers.dart';
import 'package:centers_app/features/auth/presentation/widgets/auth_form.dart';
import 'package:centers_app/features/auth/presentation/widgets/new_password_fields.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

/// Teacher self-registration. On success the session is installed and the
/// router opens the home screen, which shows the new Teacher ID.
class TeacherSignupScreen extends ConsumerStatefulWidget {
  const new({super.key});

  @override
  ConsumerState<TeacherSignupScreen> createState() =>
      _TeacherSignupScreenState();
}

class _TeacherSignupScreenState extends ConsumerState<TeacherSignupScreen> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _username = TextEditingController();
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  bool _busy = false;
  Failure? _failure;

  @override
  void dispose() {
    for (final c in [_name, _phone, _username, _password, _confirm]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy || !_form.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _failure = null;
    });
    // TODO(P1-1): pass the Turnstile token once the CAPTCHA widget lands.
    final result = await ref
        .read(authRepositoryProvider)
        .signUpTeacher(
          username: _username.text.toLowerCase(),
          password: _password.text,
          fullName: _name.text,
          phone: _phone.text,
        );
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (result case Err(:final failure)) _failure = failure;
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return AuthPage(
      title: l10n.teacherSignupTitle,
      children: [
        Form(
          key: _form,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AuthTextField(
                controller: _name,
                label: l10n.fullNameLabel,
                autofillHints: const [AutofillHints.name],
                validator: AuthValidators.required(l10n),
              ),
              const SizedBox(height: 16),
              AuthTextField(
                controller: _phone,
                label: l10n.phoneLabel,
                keyboardType: TextInputType.phone,
                textDirection: TextDirection.ltr,
                validator: AuthValidators.phone(l10n),
              ),
              const SizedBox(height: 16),
              AuthTextField(
                controller: _username,
                label: l10n.usernameLabel,
                textDirection: TextDirection.ltr,
                validator: AuthValidators.username(l10n),
              ),
              const SizedBox(height: 4),
              Text(
                l10n.usernameRule,
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 16),
              NewPasswordFields(
                password: _password,
                confirm: _confirm,
                identity: () => [_username.text, _phone.text],
                onSubmitted: _submit,
              ),
              const SizedBox(height: 24),
              FailureText(_failure),
              SubmitButton(
                label: l10n.createAccount,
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
