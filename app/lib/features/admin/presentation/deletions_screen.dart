import 'package:centers_app/core/time/center_time.dart';
import 'package:centers_app/core/widgets/actions.dart';
import 'package:centers_app/core/widgets/data_page.dart';
import 'package:centers_app/core/widgets/icon_badge.dart';
import 'package:centers_app/features/admin/domain/admin_models.dart';
import 'package:centers_app/features/admin/presentation/admin_providers.dart';
import 'package:centers_app/features/auth/domain/app_role.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

/// People who asked for their account to be deleted, oldest first.
class DeletionsScreen extends ConsumerWidget {
  const new({super.key});

  Future<void> _finish(
    BuildContext context,
    WidgetRef ref,
    DeletionRequest r,
  ) async {
    final l10n = AppLocalizations.of(context);
    final sure = await confirmAction(
      context,
      title: l10n.deletionFinish,
      body: l10n.deletionFinishBody(r.name),
      action: l10n.deletionFinish,
    );
    if (!sure || !context.mounted) return;
    final result = await ref
        .read(adminRepositoryProvider)
        .finishDeletion(r.userId);
    if (!context.mounted) return;
    reportResult(
      context,
      result,
      l10n.deletionDone,
      conflict: l10n.deletionCenterOpen,
    );
    ref.invalidate(deletionsProvider);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final time = CenterTime();
    return DataPage<List<DeletionRequest>>(
      title: l10n.deletionRequests,
      value: ref.watch(deletionsProvider),
      onRefresh: () => ref.invalidate(deletionsProvider),
      isEmpty: (rows) => rows.isEmpty,
      emptyMessage: l10n.noDeletionRequests,
      builder: (context, rows) => [
        for (final r in rows)
          ListTile(
            isThreeLine: true,
            leading: PersonBadge(r.name),
            title: Text(r.name),
            subtitle: Text(
              [
                switch (r.role) {
                  AppRole.centerOwner => l10n.roleCenterOwner,
                  AppRole.centerStaff => l10n.roleCenterStaff,
                  AppRole.teacher => l10n.roleTeacher,
                  _ => l10n.roleStudent,
                },
                ?r.centers,
                l10n.deletionAsked(time.date(r.at, l10n.localeName)),
              ].join('\n'),
            ),
            trailing: TextButton(
              onPressed: () => _finish(context, ref, r),
              child: Text(l10n.deletionFinish),
            ),
          ),
      ],
    );
  }
}
