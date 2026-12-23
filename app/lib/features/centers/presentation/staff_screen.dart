import 'package:centers_app/core/credentials.dart';
import 'package:centers_app/core/widgets/actions.dart';
import 'package:centers_app/core/widgets/data_page.dart';
import 'package:centers_app/core/widgets/form_dialog.dart';
import 'package:centers_app/core/widgets/icon_badge.dart';
import 'package:centers_app/features/auth/presentation/widgets/auth_form.dart';
import 'package:centers_app/features/centers/domain/center_models.dart';
import 'package:centers_app/features/centers/presentation/center_providers.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

String permissionLabel(AppLocalizations l10n, StaffPermission p) => switch (p) {
  StaffPermission.studentsRead => l10n.permStudentsRead,
  StaffPermission.studentsWrite => l10n.permStudentsWrite,
  StaffPermission.attendanceRecord => l10n.permAttendanceRecord,
  StaffPermission.attendanceEdit => l10n.permAttendanceEdit,
  StaffPermission.catalogManage => l10n.permCatalogManage,
  StaffPermission.teachersInvite => l10n.permTeachersInvite,
  StaffPermission.paymentsCollect => l10n.permPaymentsCollect,
  StaffPermission.paymentsVoid => l10n.permPaymentsVoid,
  StaffPermission.receiptsPrint => l10n.permReceiptsPrint,
  StaffPermission.accountingView => l10n.permAccountingView,
  StaffPermission.examsManage => l10n.permExamsManage,
  StaffPermission.cashboxManage => l10n.permCashboxManage,
  StaffPermission.guardiansManage => l10n.permGuardiansManage,
  StaffPermission.reportsView => l10n.permReportsView,
};

/// The owner's staff accounts and what each may do.
class StaffScreen extends ConsumerWidget {
  const new({super.key});

  static List<Widget> _permissions(
    AppLocalizations l10n,
    Set<StaffPermission> chosen,
    StateSetter update,
  ) => [
    for (final p in StaffPermission.values)
      CheckboxListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(permissionLabel(l10n, p)),
        value: chosen.contains(p),
        onChanged: (on) =>
            update(() => on ?? false ? chosen.add(p) : chosen.remove(p)),
      ),
  ];

  Future<void> _create(BuildContext context, WidgetRef ref) async {
    final l10n = AppLocalizations.of(context);
    var name = '';
    var username = '';
    final chosen = <StaffPermission>{};
    final created = await showFormDialog<NewCredentials>(
      context,
      title: l10n.addStaff,
      fields: (update) => [
        FormInput(
          label: l10n.fullNameLabel,
          validator: FormRules.length(l10n),
          onChanged: (v) => name = v,
        ),
        FormInput(
          label: l10n.usernameLabel,
          ltr: true,
          validator: AuthValidators.username(l10n),
          onChanged: (v) => username = v,
        ),
        Text(l10n.permissionsTitle),
        ..._permissions(l10n, chosen, update),
      ],
      save: () => ref
          .read(centerRepositoryProvider)
          .createStaff(
            name: name.trim(),
            username: username.trim().toLowerCase(),
            permissions: chosen,
          ),
    );
    if (created == null || !context.mounted) return;
    ref.invalidate(staffProvider);
    await showCredentials(context, created.value);
  }

  Future<void> _edit(BuildContext context, WidgetRef ref, StaffMember m) async {
    final l10n = AppLocalizations.of(context);
    final chosen = {...m.permissions};
    final saved = await showFormDialog<void>(
      context,
      title: l10n.permissionsOf(m.name),
      fields: (update) => _permissions(l10n, chosen, update),
      save: () =>
          ref.read(centerRepositoryProvider).setPermissions(m.userId, chosen),
    );
    if (saved != null) ref.invalidate(staffProvider);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final repo = ref.read(centerRepositoryProvider);
    return DataPage<List<StaffMember>>(
      title: l10n.staffTitle,
      value: ref.watch(staffProvider),
      onRefresh: () => ref.invalidate(staffProvider),
      isEmpty: (staff) => staff.isEmpty,
      emptyMessage: l10n.noStaff,
      addLabel: l10n.addStaff,
      onAdd: () => _create(context, ref),
      builder: (context, staff) => [
        for (final m in staff)
          ListTile(
            leading: PersonBadge(m.name),
            title: Text(m.name),
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(m.username, textDirection: TextDirection.ltr),
                Text(
                  m.permissions.isEmpty
                      ? l10n.noPermissions
                      : m.permissions
                            .map((p) => permissionLabel(l10n, p))
                            .join('، '),
                ),
                if (m.disabled) StatusMark(l10n.disabled),
              ],
            ),
            onTap: () => _edit(context, ref, m),
            trailing: AccountActions(
              reset: () => repo.resetPassword(m.userId),
              setDisabled: ({required disabled}) =>
                  repo.setStaffDisabled(m.userId, disabled: disabled),
              forbidden: l10n.lockedByPlatform,
              name: m.name,
              login: m.username,
              disabled: m.disabled,
              onChanged: () => ref.invalidate(staffProvider),
            ),
          ),
      ],
    );
  }
}
