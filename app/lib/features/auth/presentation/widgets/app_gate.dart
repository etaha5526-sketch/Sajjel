import 'dart:async';

import 'package:centers_app/core/config/app_flavor.dart';
import 'package:centers_app/core/logging/app_log.dart';
import 'package:centers_app/core/security/platform_security.dart';
import 'package:centers_app/features/attendance/presentation/attendance_providers.dart';
import 'package:centers_app/features/auth/domain/app_role.dart';
import 'package:centers_app/features/auth/domain/auth_status.dart';
import 'package:centers_app/features/auth/presentation/app_lock.dart';
import 'package:centers_app/features/auth/presentation/auth_providers.dart';
import 'package:centers_app/features/auth/presentation/widgets/sign_out.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

/// Wraps every screen: idle lock, remote sign-out check, and the reaction to a
/// rooted device (blocks the admin app, warns centers and teachers).
class AppGate extends ConsumerStatefulWidget {
  const new({
    required this.flavor,
    required this.child,
    this.enforceIntegrity = !kDebugMode,
    super.key,
  });

  final AppFlavor flavor;
  final Widget child;

  /// Off in debug builds: emulators look rooted.
  final bool enforceIntegrity;

  @override
  ConsumerState<AppGate> createState() => _AppGateState();
}

class _AppGateState extends ConsumerState<AppGate> {
  late final AppLifecycleListener _lifecycle;
  late final Timer _timer;
  bool _warningDismissed = false;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onHide: () => ref.read(appLockProvider.notifier).save(),
      onShow: () {
        ref.read(appLockProvider.notifier).check();
        _verifySession();
        ref.read(offlineAttendanceProvider).resumed();
      },
    );
    _timer = Timer.periodic(
      const Duration(seconds: 15),
      (_) => ref.read(appLockProvider.notifier).check(),
    );
    _verifySession();
    ref.read(offlineAttendanceProvider).resumed();
  }

  /// Signs out here if this session was ended elsewhere (password reset,
  /// disabled account, "sign out everywhere").
  void _verifySession() => ref.read(authRepositoryProvider).verifySession();

  @override
  void dispose() {
    _lifecycle.dispose();
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(integritySignalsProvider, (_, next) {
      for (final signal in next.value ?? const <String>[]) {
        AppLog.warning(LogEvent.deviceIntegrity, code: signal);
      }
    });
    final compromised =
        widget.enforceIntegrity &&
        (ref.watch(integritySignalsProvider).value ?? const []).isNotEmpty;
    final isAdminApp = widget.flavor == AppFlavor.admin;
    if (compromised && isAdminApp) return const _BlockedDevice();

    final locked = ref.watch(appLockProvider.select((s) => s.locked));
    final role = switch (ref.watch(authStatusProvider)) {
      SignedIn(:final role) => role,
      SignedOut() => null,
    };
    final warn =
        compromised &&
        !_warningDismissed &&
        role != null &&
        role != AppRole.student;

    Widget app = Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (_) => ref.read(appLockProvider.notifier).activity(),
      child: Column(
        children: [
          if (warn)
            _RootWarning(
              onDismiss: () => setState(() => _warningDismissed = true),
            ),
          Expanded(child: widget.child),
        ],
      ),
    );
    // Kept alive but hidden, so a half-filled form survives the lock.
    app = Stack(
      children: [
        ExcludeFocus(
          excluding: locked,
          child: Offstage(offstage: locked, child: app),
        ),
        if (locked) const Positioned.fill(child: LockScreen()),
      ],
    );
    return isAdminApp ? SecureScreen(child: app) : app;
  }
}

/// Covers the app after the idle limit. Only a biometric check (if the user
/// turned it on) or a new sign-in opens it.
class LockScreen extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final biometric = ref.watch(appLockProvider.select((s) => s.biometric));
    return _MessagePage(
      icon: Icons.lock_outline,
      title: l10n.lockedTitle,
      body: biometric ? l10n.lockedBiometricBody : l10n.lockedBody,
      actions: [
        if (biometric)
          FilledButton.icon(
            icon: const Icon(Icons.fingerprint),
            onPressed: () =>
                ref.read(appLockProvider.notifier).unlock(l10n.biometricReason),
            label: Text(l10n.unlockWithBiometrics),
          ),
        OutlinedButton(
          onPressed: () => signOut(context, ref),
          child: Text(l10n.signInAgain),
        ),
      ],
    );
  }
}

class _BlockedDevice extends StatelessWidget {
  const new();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return _MessagePage(
      icon: Icons.gpp_bad_outlined,
      title: l10n.deviceBlockedTitle,
      body: l10n.deviceBlockedBody,
    );
  }
}

class _RootWarning extends StatelessWidget {
  const new({required this.onDismiss});

  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: colors.errorContainer,
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Row(
            children: [
              Icon(Icons.gpp_maybe_outlined, color: colors.onErrorContainer),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  l10n.deviceWarning,
                  style: TextStyle(color: colors.onErrorContainer),
                ),
              ),
              TextButton(onPressed: onDismiss, child: Text(l10n.understood)),
            ],
          ),
        ),
      ),
    );
  }
}

class _MessagePage extends StatelessWidget {
  const new({
    required this.icon,
    required this.title,
    required this.body,
    this.actions = const [],
  });

  final IconData icon;
  final String title;
  final String body;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: Column(
                spacing: 16,
                children: [
                  Icon(icon, size: 56, color: theme.colorScheme.primary),
                  Text(
                    title,
                    style: theme.textTheme.headlineSmall,
                    textAlign: TextAlign.center,
                  ),
                  Text(body, textAlign: TextAlign.center),
                  for (final action in actions)
                    SizedBox(width: double.infinity, height: 48, child: action),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
