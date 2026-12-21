import 'package:centers_app/core/config/app_branding.dart';
import 'package:centers_app/features/auth/presentation/auth_routes.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

/// Entry screen of the public flavor: pick how to sign in.
class WelcomeScreen extends StatelessWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final lang = Localizations.localeOf(context).languageCode;
    final theme = Theme.of(context);
    Widget primary(String label, String route) => Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: FilledButton(
        style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
        onPressed: () => context.push(route),
        child: Text(label),
      ),
    );
    Widget secondary(String label, String route) => TextButton(
      style: TextButton.styleFrom(minimumSize: const Size.fromHeight(48)),
      onPressed: () => context.push(route),
      child: Text(label),
    );

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    l10n.welcomeTitle(AppBranding.nameFor(lang)),
                    style: theme.textTheme.headlineSmall?.copyWith(
                      color: theme.colorScheme.primary,
                      fontWeight: FontWeight.w700,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    AppBranding.taglineFor(lang),
                    style: theme.textTheme.titleMedium,
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 32),
                  primary(l10n.studentLoginTitle, AuthRoutes.studentLogin),
                  primary(l10n.teacherLoginTitle, AuthRoutes.teacherLogin),
                  primary(l10n.centerLoginTitle, AuthRoutes.centerLogin),
                  const SizedBox(height: 8),
                  secondary(l10n.teacherSignupTitle, AuthRoutes.teacherSignup),
                  secondary(l10n.firstTimeActivate, AuthRoutes.activate),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
