import 'package:centers_app/core/time/center_time.dart';
import 'package:centers_app/core/widgets/actions.dart';
import 'package:centers_app/core/widgets/async_result_view.dart';
import 'package:centers_app/features/auth/presentation/auth_providers.dart';
import 'package:centers_app/features/auth/presentation/widgets/auth_form.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

/// Asks for the account to be deleted, or takes that back (the stores require
/// it inside the app).
class DeleteAccountScreen extends ConsumerStatefulWidget {
  const new({super.key});

  @override
  ConsumerState<DeleteAccountScreen> createState() => _DeleteAccountState();
}

class _DeleteAccountState extends ConsumerState<DeleteAccountScreen> {
  bool _busy = false;

  Future<void> _set({required bool wanted}) async {
    final l10n = AppLocalizations.of(context);
    if (wanted) {
      final sure = await confirmAction(
        context,
        title: l10n.deleteAccount,
        body: l10n.deleteAccountConfirm,
        action: l10n.deleteAccountAsk,
      );
      if (!sure || !mounted) return;
    }
    setState(() => _busy = true);
    final result = await ref
        .read(authRepositoryProvider)
        .requestDeletion(wanted: wanted);
    if (!mounted) return;
    setState(() => _busy = false);
    reportResult(
      context,
      result,
      wanted ? l10n.deleteAccountSent : l10n.deleteAccountCancelled,
    );
    ref.invalidate(deletionRequestProvider);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return AuthPage(
      title: l10n.deleteAccount,
      children: [
        Text(l10n.deleteAccountWhat),
        const SizedBox(height: 12),
        Text(l10n.deleteAccountStays),
        const SizedBox(height: 24),
        AsyncResultView<DateTime?>(
          value: ref.watch(deletionRequestProvider),
          onRetry: () => ref.invalidate(deletionRequestProvider),
          builder: (_, at) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 12,
            children: at == null
                ? [
                    SubmitButton(
                      label: l10n.deleteAccountAsk,
                      busy: _busy,
                      onPressed: () => _set(wanted: true),
                    ),
                  ]
                : [
                    Text(
                      l10n.deleteAccountPending(
                        CenterTime().date(at, l10n.localeName),
                      ),
                    ),
                    SubmitButton(
                      label: l10n.deleteAccountCancel,
                      busy: _busy,
                      onPressed: () => _set(wanted: false),
                    ),
                  ],
          ),
        ),
      ],
    );
  }
}
