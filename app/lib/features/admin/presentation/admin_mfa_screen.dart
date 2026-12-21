import 'dart:async';

import 'package:centers_app/core/error/failure.dart';
import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/features/auth/domain/auth_repository.dart';
import 'package:centers_app/features/auth/presentation/auth_providers.dart';
import 'package:centers_app/features/auth/presentation/widgets/auth_form.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

/// TOTP step for the platform admin: enrolls an authenticator on first use,
/// then verifies a 6-digit code to reach AAL2 (CLAUDE.md §6).
class AdminMfaScreen extends ConsumerStatefulWidget {
  const new({super.key});

  @override
  ConsumerState<AdminMfaScreen> createState() => _AdminMfaScreenState();
}

class _AdminMfaScreenState extends ConsumerState<AdminMfaScreen> {
  final _form = GlobalKey<FormState>();
  final _code = TextEditingController();
  bool _loading = true;
  bool _busy = false;
  Failure? _failure;
  String? _factorId;
  TotpEnrollment? _enrollment;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _failure = null;
    });
    final repo = ref.read(authRepositoryProvider);
    final existing = await repo.verifiedTotpFactor();
    if (!mounted) return;
    switch (existing) {
      case Err(:final failure):
        setState(() {
          _loading = false;
          _failure = failure;
        });
        return;
      case Ok(value: final String id):
        setState(() {
          _loading = false;
          _factorId = id;
        });
        return;
      case Ok():
        final enrollment = await repo.enrollTotp();
        if (!mounted) return;
        setState(() {
          _loading = false;
          switch (enrollment) {
            case Ok(:final value):
              _enrollment = value;
              _factorId = value.factorId;
            case Err(:final failure):
              _failure = failure;
          }
        });
    }
  }

  Future<void> _verify() async {
    final factorId = _factorId;
    if (_busy || factorId == null || !_form.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _failure = null;
    });
    final result = await ref
        .read(authRepositoryProvider)
        .verifyTotp(factorId: factorId, code: _code.text);
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (result case Err(:final failure)) {
        _failure = failure;
        _code.clear();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final enrollment = _enrollment;
    return AuthPage(
      title: l10n.mfaTitle,
      actions: [
        TextButton(
          onPressed: () => ref.read(authRepositoryProvider).signOut(),
          child: Text(l10n.signOut),
        ),
      ],
      children: [
        if (_loading)
          const Center(child: CircularProgressIndicator())
        else ...[
          if (enrollment != null) ...[
            Text(l10n.mfaEnrollIntro),
            const SizedBox(height: 16),
            Center(
              child: ColoredBox(
                color: Colors.white,
                child: QrImageView(
                  data: enrollment.uri,
                  size: 200,
                  semanticsLabel: l10n.mfaQrLabel,
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text(l10n.mfaSecretLabel),
            Row(
              children: [
                Expanded(
                  child: Text(
                    enrollment.secret,
                    textDirection: TextDirection.ltr,
                  ),
                ),
                IconButton(
                  tooltip: l10n.copy,
                  icon: const Icon(Icons.copy),
                  onPressed: () =>
                      Clipboard.setData(ClipboardData(text: enrollment.secret)),
                ),
              ],
            ),
            const SizedBox(height: 16),
          ] else if (_factorId != null)
            Text(l10n.mfaVerifyIntro),
          if (_factorId == null) ...[
            FailureText(_failure),
            OutlinedButton(onPressed: _load, child: Text(l10n.retry)),
          ] else
            Form(
              key: _form,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SizedBox(height: 16),
                  AuthTextField(
                    controller: _code,
                    label: l10n.mfaCodeLabel,
                    digitsOnly: true,
                    textDirection: TextDirection.ltr,
                    validator: (v) =>
                        (v ?? '').length == 6 ? null : l10n.mfaCodeRule,
                  ),
                  const SizedBox(height: 24),
                  FailureText(_failure),
                  SubmitButton(
                    label: l10n.mfaVerifyAction,
                    busy: _busy,
                    onPressed: _verify,
                  ),
                ],
              ),
            ),
        ],
      ],
    );
  }
}
