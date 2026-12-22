import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/core/widgets/async_result_view.dart';
import 'package:centers_app/features/auth/domain/app_role.dart';
import 'package:centers_app/features/auth/domain/auth_repository.dart';
import 'package:centers_app/features/auth/domain/auth_status.dart';
import 'package:centers_app/features/auth/presentation/auth_providers.dart';
import 'package:centers_app/features/auth/presentation/widgets/account_menu.dart';
import 'package:centers_app/features/auth/presentation/widgets/auth_form.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

final FutureProvider<Result<Profile>> profileProvider =
    FutureProvider.autoDispose<Result<Profile>>(
      (ref) => ref.watch(authRepositoryProvider).myProfile(),
    );

String roleLabel(AppLocalizations l10n, AppRole role) => switch (role) {
  AppRole.platformAdmin => l10n.rolePlatformAdmin,
  AppRole.centerOwner => l10n.roleCenterOwner,
  AppRole.centerStaff => l10n.roleCenterStaff,
  AppRole.teacher => l10n.roleTeacher,
  AppRole.student => l10n.roleStudent,
};

/// Role-based home. Phase 1 shows the account; later phases add each role's
/// modules here.
class HomeScreen extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final status = ref.watch(authStatusProvider);
    if (status is! SignedIn) return const SizedBox.shrink();

    return AuthPage(
      title: roleLabel(l10n, status.role),
      actions: const [AccountMenu()],
      children: [
        AsyncResultView(
          value: ref.watch(profileProvider),
          onRetry: () => ref.invalidate(profileProvider),
          builder: (context, profile) => _ProfileView(profile: profile),
        ),
        if (status.role == AppRole.platformAdmin) ...[
          const SizedBox(height: 16),
          Text(l10n.adminUsesAdminApp, textAlign: TextAlign.center),
        ],
      ],
    );
  }
}

class _ProfileView extends StatelessWidget {
  const new({required this.profile});

  final Profile profile;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final code = profile.teacherCode;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          l10n.helloName(profile.displayName),
          style: theme.textTheme.headlineSmall,
        ),
        const SizedBox(height: 8),
        Text(l10n.homeComingSoon, style: theme.textTheme.bodyMedium),
        if (code != null) ...[
          const SizedBox(height: 24),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(l10n.teacherIdLabel, style: theme.textTheme.titleMedium),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          code,
                          textDirection: TextDirection.ltr,
                          style: theme.textTheme.headlineSmall?.copyWith(
                            letterSpacing: 2,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: l10n.copy,
                        icon: const Icon(Icons.copy),
                        onPressed: () async {
                          await Clipboard.setData(ClipboardData(text: code));
                          if (!context.mounted) return;
                          ScaffoldMessenger.of(
                            context,
                          ).showSnackBar(SnackBar(content: Text(l10n.copied)));
                        },
                      ),
                    ],
                  ),
                  Text(l10n.teacherIdHint, style: theme.textTheme.bodySmall),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }
}
