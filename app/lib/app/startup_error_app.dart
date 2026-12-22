import 'package:centers_app/app/app.dart';
import 'package:centers_app/core/theme/app_theme.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:material_ui/material_ui.dart';

/// Shown when the app cannot start, instead of an endless blank screen.
/// [code] is a fixed short code, never an exception text.
class StartupErrorApp extends StatelessWidget {
  const new({required this.code, super.key});

  final String code;

  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: AppTheme.light(),
    locale: CentersApp.defaultLocale,
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    home: Scaffold(
      body: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Builder(
              builder: (context) => Text(
                AppLocalizations.of(context).startupFailed(code),
                textAlign: TextAlign.center,
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
