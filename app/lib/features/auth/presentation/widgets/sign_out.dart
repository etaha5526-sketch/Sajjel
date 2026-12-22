import 'package:centers_app/core/widgets/actions.dart';
import 'package:centers_app/features/attendance/presentation/attendance_providers.dart';
import 'package:centers_app/features/auth/presentation/auth_providers.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

/// Signs out, after a warning when records on this phone are not sent yet:
/// they wait until the same user signs in on it again.
Future<void> signOut(
  BuildContext context,
  WidgetRef ref, {
  bool everywhere = false,
}) async {
  final auth = ref.read(authRepositoryProvider);
  final offline = ref.read(offlineAttendanceProvider);
  if (offline.records.isNotEmpty) await offline.sync();
  if (!context.mounted) return;
  final left = offline.records.length;
  if (left > 0) {
    final l10n = AppLocalizations.of(context);
    final sure = await confirmAction(
      context,
      title: l10n.signOut,
      body: l10n.signOutUnsent(left),
      action: l10n.signOut,
    );
    if (!sure) return;
  }
  await auth.signOut(everywhere: everywhere);
}
