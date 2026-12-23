import 'package:centers_app/core/config/app_branding.dart';
import 'package:centers_app/core/config/app_providers.dart';
import 'package:centers_app/core/theme/app_theme.dart';
import 'package:centers_app/features/auth/presentation/widgets/app_gate.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:material_ui/material_ui.dart';

/// Root widget shared by both flavors. Each entrypoint passes its own router
/// so admin routes never exist in the public build (ADR-0004).
class CentersApp extends ConsumerWidget {
  const new({required this.routerProvider, super.key});

  final Provider<GoRouter> routerProvider;

  /// Arabic first (CLAUDE.md §11).
  static const Locale defaultLocale = Locale('ar');

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Dates and times use 0-9 like the amounts beside them (CLAUDE.md §11).
    DateFormat.useNativeDigitsByDefaultFor('ar', false);
    return MaterialApp.router(
      onGenerateTitle: (context) =>
          AppBranding.nameFor(Localizations.localeOf(context).languageCode),
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      locale: defaultLocale,
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      routerConfig: ref.watch(routerProvider),
      builder: (context, child) => AnnotatedRegion(
        // Pages without a bar of their own.
        value: AppTheme.onLight,
        child: AppGate(
          flavor: ref.watch(appFlavorProvider),
          child: child ?? const SizedBox.shrink(),
        ),
      ),
    );
  }
}
