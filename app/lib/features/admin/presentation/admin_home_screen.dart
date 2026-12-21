import 'package:centers_app/features/auth/presentation/auth_providers.dart';
import 'package:centers_app/features/auth/presentation/widgets/auth_form.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

/// Admin-only home. Must be imported only from the admin entrypoint and
/// other files under `features/admin/` (ADR-0004).
class AdminHomeScreen extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    return AuthPage(
      title: l10n.adminWelcomeTitle,
      actions: [
        TextButton(
          onPressed: () => ref.read(authRepositoryProvider).signOut(),
          child: Text(l10n.signOut),
        ),
      ],
      children: [Text(l10n.adminWelcomeBody, textAlign: TextAlign.center)],
    );
  }
}

/// Shown when a non-admin account signs in to the admin app.
class NotAdminScreen extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    return AuthPage(
      title: l10n.adminWelcomeTitle,
      children: [
        Text(l10n.notAnAdminAccount, textAlign: TextAlign.center),
        const SizedBox(height: 24),
        FilledButton(
          onPressed: () => ref.read(authRepositoryProvider).signOut(),
          child: Text(l10n.signOut),
        ),
      ],
    );
  }
}
