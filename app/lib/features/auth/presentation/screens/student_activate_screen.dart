import 'package:centers_app/core/config/app_providers.dart';
import 'package:centers_app/core/error/failure.dart';
import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/features/auth/presentation/auth_providers.dart';
import 'package:centers_app/features/auth/presentation/widgets/auth_form.dart';
import 'package:centers_app/features/auth/presentation/widgets/captcha.dart';
import 'package:centers_app/features/auth/presentation/widgets/new_password_fields.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

/// First-time student activation: center code + student number + one-time
/// activation code (from the student card), then the student's own password.
class StudentActivateScreen extends ConsumerStatefulWidget {
  const new({super.key});

  @override
  ConsumerState<StudentActivateScreen> createState() =>
      _StudentActivateScreenState();
}

class _StudentActivateScreenState extends ConsumerState<StudentActivateScreen> {
  final _form = GlobalKey<FormState>();
  final _center = TextEditingController();
  final _number = TextEditingController();
  final _code = TextEditingController();
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  final _captcha = CaptchaController();
  bool _busy = false;
  Failure? _failure;

  @override
  void dispose() {
    for (final c in [_center, _number, _code, _password, _confirm]) {
      c.dispose();
    }
    _captcha.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy || !_form.currentState!.validate()) return;
    if (ref.read(appEnvProvider).captchaEnabled && _captcha.token == null) {
      setState(() => _failure = const CaptchaFailure());
      return;
    }
    setState(() {
      _busy = true;
      _failure = null;
    });
    final result = await ref
        .read(authRepositoryProvider)
        .activateStudent(
          centerCode: _center.text,
          studentNumber: int.parse(_number.text),
          activationCode: _code.text,
          password: _password.text,
          captchaToken: _captcha.token,
        );
    if (!mounted) return;
    if (result is Err) _captcha.reset();
    setState(() {
      _busy = false;
      if (result case Err(:final failure)) _failure = failure;
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final required = AuthValidators.required(l10n);
    return AuthPage(
      title: l10n.activateTitle,
      children: [
        Text(l10n.activateIntro),
        const SizedBox(height: 16),
        Form(
          key: _form,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AuthTextField(
                controller: _center,
                label: l10n.centerCodeLabel,
                textDirection: TextDirection.ltr,
                validator: required,
              ),
              const SizedBox(height: 16),
              AuthTextField(
                controller: _number,
                label: l10n.studentNumberLabel,
                digitsOnly: true,
                textDirection: TextDirection.ltr,
                validator: required,
              ),
              const SizedBox(height: 16),
              AuthTextField(
                controller: _code,
                label: l10n.activationCodeLabel,
                textDirection: TextDirection.ltr,
                validator: required,
              ),
              const SizedBox(height: 16),
              NewPasswordFields(
                password: _password,
                confirm: _confirm,
                identity: () => [_number.text, _center.text],
                onSubmitted: _submit,
              ),
              const SizedBox(height: 24),
              CaptchaBox(controller: _captcha, env: ref.watch(appEnvProvider)),
              FailureText(_failure),
              SubmitButton(
                label: l10n.activateAction,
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
