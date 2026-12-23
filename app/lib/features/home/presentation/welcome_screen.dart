import 'package:centers_app/core/config/app_branding.dart';
import 'package:centers_app/core/theme/app_accents.dart';
import 'package:centers_app/core/widgets/icon_badge.dart';
import 'package:centers_app/core/widgets/motion.dart';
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
    Widget door(
      int i,
      IconData icon,
      AppAccent accent,
      String label,
      String route,
    ) => Entrance(
      index: i + 1,
      child: PressScale(
        child: Card(
          margin: const EdgeInsets.only(bottom: 12),
          clipBehavior: Clip.antiAlias,
          child: ListTile(
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 16,
              vertical: 10,
            ),
            leading: IconBadge(icon, accent, size: 48),
            title: Text(label, style: theme.textTheme.titleMedium),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push(route),
          ),
        ),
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
                  Entrance(
                    child: Center(
                      child: Image.asset(
                        AppBranding.logoFor(lang),
                        width: 180,
                        semanticLabel: l10n.welcomeTitle(
                          AppBranding.nameFor(lang),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    AppBranding.taglineFor(lang),
                    style: theme.textTheme.titleMedium,
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 40),
                  door(
                    0,
                    Icons.backpack_rounded,
                    AppAccent.green,
                    l10n.studentLoginTitle,
                    AuthRoutes.studentLogin,
                  ),
                  door(
                    1,
                    Icons.school_rounded,
                    AppAccent.blue,
                    l10n.teacherLoginTitle,
                    AuthRoutes.teacherLogin,
                  ),
                  door(
                    2,
                    Icons.storefront_rounded,
                    AppAccent.gold,
                    l10n.centerLoginTitle,
                    AuthRoutes.centerLogin,
                  ),
                  const SizedBox(height: 8),
                  secondary(l10n.teacherSignupTitle, AuthRoutes.teacherSignup),
                  secondary(l10n.firstTimeActivate, AuthRoutes.activate),
                  Wrap(
                    alignment: WrapAlignment.center,
                    children: [
                      TextButton(
                        onPressed: () => context.push(AuthRoutes.privacy),
                        child: Text(l10n.privacyPolicy),
                      ),
                      TextButton(
                        onPressed: () => context.push(AuthRoutes.terms),
                        child: Text(l10n.termsOfUse),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
