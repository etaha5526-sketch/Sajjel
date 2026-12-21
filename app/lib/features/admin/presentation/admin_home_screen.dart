import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:material_ui/material_ui.dart';

/// Admin-only placeholder. Must be imported only from the admin entrypoint
/// and other files under `features/admin/` (ADR-0004).
class AdminHomeScreen extends StatelessWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(l10n.adminWelcomeTitle)),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(l10n.adminWelcomeBody, textAlign: TextAlign.center),
        ),
      ),
    );
  }
}
