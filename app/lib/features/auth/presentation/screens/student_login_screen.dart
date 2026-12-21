import 'package:centers_app/core/error/failure.dart';
import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/features/auth/presentation/auth_providers.dart';
import 'package:centers_app/features/auth/presentation/auth_routes.dart';
import 'package:centers_app/features/auth/presentation/widgets/auth_form.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

/// Student sign-in: center code + student number + password.
class StudentLoginScreen extends ConsumerStatefulWidget {
  const new({super.key});

  @override
  ConsumerState<StudentLoginScreen> createState() => _StudentLoginScreenState();
}

class _StudentLoginScreenState extends ConsumerState<StudentLoginScreen> {
  final _form = GlobalKey<FormState>();
  final _center = TextEditingController();
  final _number = TextEditingController();
  final _password = TextEditingController();
  bool _busy = false;
  Failure? _failure;

  @override
  void dispose() {
    _center.dispose();
    _number.dispose();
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
        .signInStudent(
          centerCode: _center.text,
          studentNumber: int.parse(_number.text),
          password: _password.text,
        );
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
    final required = AuthValidators.required(l10n);
    return AuthPage(
      title: l10n.studentLoginTitle,
      children: [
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
              PasswordField(
                controller: _password,
                label: l10n.passwordLabel,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => _submit(),
                validator: required,
              ),
              const SizedBox(height: 24),
              FailureText(_failure),
              SubmitButton(label: l10n.signIn, busy: _busy, onPressed: _submit),
            ],
          ),
        ),
        const SizedBox(height: 16),
        TextButton(
          onPressed: () => context.push(AuthRoutes.activate),
          child: Text(l10n.firstTimeActivate),
        ),
        Text(
          l10n.studentForgotPasswordHint,
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    );
  }
}
