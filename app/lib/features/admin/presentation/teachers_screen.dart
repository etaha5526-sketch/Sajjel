import 'package:centers_app/core/widgets/actions.dart';
import 'package:centers_app/core/widgets/icon_badge.dart';
import 'package:centers_app/core/widgets/paged_list.dart';
import 'package:centers_app/features/admin/domain/admin_models.dart';
import 'package:centers_app/features/admin/domain/admin_repository.dart';
import 'package:centers_app/features/admin/presentation/admin_providers.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

/// All teachers of the platform with the centers they work in.
class AdminTeachersScreen extends ConsumerStatefulWidget {
  const new({super.key});

  @override
  ConsumerState<AdminTeachersScreen> createState() => _AdminTeachersState();
}

class _AdminTeachersState extends ConsumerState<AdminTeachersScreen> {
  String _search = '';
  int _round = 0;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(l10n.adminTeachers)),
      body: Column(
        children: [
          SearchField(
            label: l10n.searchTeachers,
            onChanged: (text) => setState(() => _search = text),
          ),
          Expanded(
            child: PagedList<TeacherRow>(
              key: ValueKey((_search, _round)),
              pageSize: AdminRepository.pageSize,
              emptyMessage: l10n.noTeachers,
              load: (after) => ref
                  .read(adminRepositoryProvider)
                  .teachers(search: _search, after: after),
              itemBuilder: (context, t) => ListTile(
                isThreeLine: true,
                leading: PersonBadge(t.name),
                title: Text(t.name),
                subtitle: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${t.code} · ${t.phone}',
                      textDirection: TextDirection.ltr,
                    ),
                    Text(
                      t.centers.isEmpty
                          ? l10n.teacherNoCenters
                          : t.centers.join('، '),
                    ),
                    if (t.disabled) StatusMark(l10n.disabled),
                  ],
                ),
                trailing: AccountActions(
                  reset: () =>
                      ref.read(adminRepositoryProvider).resetPassword(t.userId),
                  setDisabled: ({required disabled}) => ref
                      .read(adminRepositoryProvider)
                      .setAccountDisabled(t.userId, disabled: disabled),
                  name: t.name,
                  login: t.username,
                  disabled: t.disabled,
                  onChanged: () => setState(() => _round++),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
