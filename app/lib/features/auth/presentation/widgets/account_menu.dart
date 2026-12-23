import 'package:centers_app/core/config/app_flavor.dart';
import 'package:centers_app/core/config/app_providers.dart';
import 'package:centers_app/core/security/biometrics.dart';
import 'package:centers_app/features/auth/domain/auth_status.dart';
import 'package:centers_app/features/auth/presentation/app_lock.dart';
import 'package:centers_app/features/auth/presentation/auth_providers.dart';
import 'package:centers_app/features/auth/presentation/auth_routes.dart';
import 'package:centers_app/features/auth/presentation/widgets/sign_out.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

enum _Action {
  password,
  biometric,
  privacy,
  terms,
  delete,
  signOut,
  signOutEverywhere,
}

/// Account actions shared by the home screens of both flavors.
class AccountMenu extends ConsumerWidget {
  const new({super.key});

  Future<void> _toggleBiometric(BuildContext context, WidgetRef ref) async {
    final l10n = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final enabled = !ref.read(appLockProvider).biometric;
    if (enabled && !await ref.read(biometricsProvider).available()) {
      messenger.showSnackBar(
        SnackBar(content: Text(l10n.biometricUnavailable)),
      );
      return;
    }
    final changed = await ref
        .read(appLockProvider.notifier)
        .setBiometric(enabled: enabled, reason: l10n.biometricReason);
    if (!changed) return;
    messenger.showSnackBar(
      SnackBar(content: Text(enabled ? l10n.biometricOn : l10n.biometricOff)),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final status = ref.watch(authStatusProvider);
    final lockable = status is SignedIn && idleLimitFor(status.role) != null;
    final biometric = ref.watch(appLockProvider.select((s) => s.biometric));
    return PopupMenuButton<_Action>(
      onSelected: (action) => switch (action) {
        _Action.password => context.push(AuthRoutes.changePassword),
        _Action.biometric => _toggleBiometric(context, ref),
        _Action.privacy => context.push(AuthRoutes.privacy),
        _Action.terms => context.push(AuthRoutes.terms),
        _Action.delete => context.push(AuthRoutes.deleteAccount),
        _Action.signOut => signOut(context, ref),
        _Action.signOutEverywhere => signOut(context, ref, everywhere: true),
      },
      itemBuilder: (context) => [
        PopupMenuItem(
          value: _Action.password,
          child: Text(l10n.changePasswordTitle),
        ),
        if (lockable)
          CheckedPopupMenuItem(
            value: _Action.biometric,
            checked: biometric,
            child: Text(l10n.unlockWithBiometrics),
          ),
        // The admin app has no such pages; it is not in any store.
        if (ref.read(appFlavorProvider) == AppFlavor.public) ...[
          PopupMenuItem(
            value: _Action.privacy,
            child: Text(l10n.privacyPolicy),
          ),
          PopupMenuItem(value: _Action.terms, child: Text(l10n.termsOfUse)),
          PopupMenuItem(value: _Action.delete, child: Text(l10n.deleteAccount)),
        ],
        PopupMenuItem(value: _Action.signOut, child: Text(l10n.signOut)),
        PopupMenuItem(
          value: _Action.signOutEverywhere,
          child: Text(l10n.signOutEverywhere),
        ),
      ],
    );
  }
}
