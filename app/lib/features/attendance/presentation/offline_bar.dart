import 'package:centers_app/core/theme/app_colors.dart';
import 'package:centers_app/features/attendance/presentation/attendance_providers.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

/// Says that there is no internet, that records wait to be sent, or that some
/// need a look. Takes no room when there is nothing to say.
class OfflineBar extends ConsumerWidget {
  const new({this.short = false, super.key});

  /// One line, for a screen without room to spare.
  final bool short;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (:offline, :records) = ref.watch(outboxProvider);
    if (!offline && records.isEmpty) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final colors = Theme.of(context).colorScheme;
    final review = records.where((r) => r.problem != null).length;
    final waiting = records.length - review;
    final (background, ink) = review > 0
        ? (colors.errorContainer, colors.onErrorContainer)
        : (AppColors.accent, AppColors.onAccent);
    final text = [
      if (offline && records.isEmpty && !short)
        l10n.offlineNotice
      else if (offline)
        l10n.offlineShort,
      if (review > 0) l10n.reviewCount(review),
      if (waiting > 0) l10n.waitingCount(waiting),
    ].join(' · ');
    return Material(
      color: background,
      child: InkWell(
        onTap: records.isEmpty
            ? null
            : () => context.push(AttendanceRoutes.unsent),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Row(
              spacing: 12,
              children: [
                Icon(
                  review > 0
                      ? Icons.report_problem
                      : offline
                      ? Icons.cloud_off
                      : Icons.cloud_upload,
                  color: ink,
                ),
                Expanded(
                  child: Text(
                    text,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: ink),
                  ),
                ),
                if (records.isNotEmpty) Icon(Icons.chevron_right, color: ink),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
