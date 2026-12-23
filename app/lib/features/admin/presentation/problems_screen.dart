import 'package:centers_app/core/theme/app_colors.dart';
import 'package:centers_app/core/time/center_time.dart';
import 'package:centers_app/core/widgets/data_page.dart';
import 'package:centers_app/features/admin/domain/admin_models.dart';
import 'package:centers_app/features/admin/presentation/admin_providers.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

/// What the nightly jobs could not do or found wrong.
class ProblemsScreen extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final time = CenterTime();
    return DataPage<List<JobProblem>>(
      title: l10n.jobProblems,
      value: ref.watch(problemsProvider),
      onRefresh: () => ref.invalidate(problemsProvider),
      isEmpty: (rows) => rows.isEmpty,
      emptyMessage: l10n.noJobProblems,
      builder: (context, rows) => [
        for (final p in rows)
          ListTile(
            leading: const Icon(Icons.warning_amber, color: AppColors.warning),
            title: Text(p.center),
            subtitle: Text(
              '${time.date(p.at, l10n.localeName)}\n${p.job}: ${p.detail}',
            ),
          ),
      ],
    );
  }
}
