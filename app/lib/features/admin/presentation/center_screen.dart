import 'package:centers_app/core/money/percent.dart';
import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/core/widgets/actions.dart';
import 'package:centers_app/core/widgets/async_result_view.dart';
import 'package:centers_app/core/widgets/icon_badge.dart';
import 'package:centers_app/features/admin/admin_router.dart';
import 'package:centers_app/features/admin/domain/admin_models.dart';
import 'package:centers_app/features/admin/presentation/admin_providers.dart';
import 'package:centers_app/features/admin/presentation/centers_screen.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

/// Everything about one center: numbers, plan, people, students.
class CenterScreen extends ConsumerWidget {
  const new({required this.centerId, super.key});

  final String centerId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    void reload() => ref.invalidate(centerProvider(centerId));
    return Scaffold(
      appBar: AppBar(title: Text(l10n.centerTitle)),
      body: AsyncResultView(
        value: ref.watch(centerProvider(centerId)),
        onRetry: reload,
        builder: (context, center) => RefreshIndicator(
          onRefresh: () => ref.refresh(centerProvider(centerId).future),
          child: _Body(center: center, reload: reload),
        ),
      ),
    );
  }
}

class _Body extends ConsumerWidget {
  const new({required this.center, required this.reload});

  final CenterDetails center;
  final VoidCallback reload;

  Future<void> _rename(BuildContext context, WidgetRef ref) async {
    final l10n = AppLocalizations.of(context);
    final name = await showDialog<String>(
      context: context,
      builder: (_) => _RenameDialog(center.name),
    );
    if (name == null || !context.mounted) return;
    final result = await ref
        .read(adminRepositoryProvider)
        .renameCenter(center.id, name);
    if (!context.mounted) return;
    if (reportResult(context, result, l10n.saved)) reload();
  }

  Future<void> _suspend(BuildContext context, WidgetRef ref) async {
    final l10n = AppLocalizations.of(context);
    final suspend = !center.suspended;
    final sure = await confirmAction(
      context,
      title: suspend ? l10n.suspendCenter : l10n.reactivateCenter,
      body: suspend
          ? l10n.suspendCenterBody(center.name)
          : l10n.reactivateCenterBody(center.name),
      action: suspend ? l10n.suspendCenter : l10n.reactivateCenter,
    );
    if (!sure || !context.mounted) return;
    final result = await ref
        .read(adminRepositoryProvider)
        .setCenterSuspended(center.id, suspended: suspend);
    if (!context.mounted) return;
    if (reportResult(context, result, l10n.saved)) reload();
  }

  Future<void> _whatsapp(
    BuildContext context,
    WidgetRef ref, {
    required bool on,
  }) async {
    final l10n = AppLocalizations.of(context);
    final sure = await confirmAction(
      context,
      title: l10n.centerWhatsapp,
      body: on
          ? l10n.centerWhatsappStartBody(center.name)
          : l10n.centerWhatsappStopBody(center.name),
      action: l10n.continueAction,
    );
    if (!sure || !context.mounted) return;
    final result = await ref
        .read(adminRepositoryProvider)
        .setWhatsapp(enabled: on, centerId: center.id);
    if (!context.mounted) return;
    if (reportResult(context, result, l10n.saved)) reload();
  }

  Future<void> _plan(BuildContext context) async {
    final changed = await showDialog<bool>(
      context: context,
      builder: (_) => _PlanDialog(center),
    );
    if (changed ?? false) reload();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context).languageCode;
    final plan = center.planName;
    String role(MemberRole r) => switch (r) {
      MemberRole.owner => l10n.roleCenterOwner,
      MemberRole.staff => l10n.roleCenterStaff,
      MemberRole.teacher => l10n.roleTeacher,
    };
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.only(bottom: 32),
      children: [
        ListTile(
          title: Text(
            center.name,
            style: Theme.of(context).textTheme.headlineSmall,
          ),
          subtitle: center.suspended
              ? Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: StatusMark(l10n.suspended),
                )
              : null,
          trailing: IconButton(
            tooltip: l10n.renameCenter,
            icon: const Icon(Icons.edit_outlined),
            onPressed: () => _rename(context, ref),
          ),
        ),
        InfoTile(l10n.centerCodeLabel, center.code, ltr: true),
        InfoTile(l10n.statActiveSubscriptions, '${center.activeSubscriptions}'),
        InfoTile(
          l10n.collectedThisMonth,
          center.collectedThisMonth.format(locale: locale),
        ),
        ListTile(
          leading: const Icon(Icons.groups_outlined),
          title: Text(l10n.studentsCount(center.students)),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => context.push(AdminRoutes.students(center.id)),
        ),
        ListTile(
          leading: const Icon(Icons.sell_outlined),
          title: Text(plan ?? l10n.noPlan),
          subtitle: center.discountBp > 0
              ? Text(l10n.discountLine(percentText(center.discountBp)))
              : null,
          trailing: const Icon(Icons.edit_outlined),
          onTap: () => _plan(context),
        ),
        if (center.billing case final billing?)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: CenterBillingLines(billing),
          ),
        ListTile(
          leading: const Icon(Icons.receipt_long_outlined),
          title: Text(l10n.invoicesTitle),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => context.push(AdminRoutes.centerInvoices(center.id)),
        ),
        SwitchListTile(
          secondary: const Icon(Icons.forum_outlined),
          title: Text(l10n.centerWhatsapp),
          value: center.whatsapp,
          onChanged: (on) => _whatsapp(context, ref, on: on),
        ),
        ListTile(
          leading: const Icon(Icons.history),
          title: Text(l10n.adminAudit),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => context.push(AdminRoutes.centerAudit(center.id)),
        ),
        SectionTitle(l10n.centerPeople),
        for (final m in center.members)
          ListTile(
            leading: PersonBadge(m.name),
            title: Text(m.name),
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${role(m.role)} · ${m.username}'),
                if (m.disabled) StatusMark(l10n.disabled),
              ],
            ),
            trailing: AccountActions(
              reset: () =>
                  ref.read(adminRepositoryProvider).resetPassword(m.userId),
              setDisabled: ({required disabled}) => ref
                  .read(adminRepositoryProvider)
                  .setAccountDisabled(m.userId, disabled: disabled),
              name: m.name,
              login: m.username,
              disabled: m.disabled,
              onChanged: reload,
            ),
          ),
        const SizedBox(height: 24),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: OutlinedButton(
            style: OutlinedButton.styleFrom(
              minimumSize: const Size.fromHeight(48),
            ),
            onPressed: () => _suspend(context, ref),
            child: Text(
              center.suspended ? l10n.reactivateCenter : l10n.suspendCenter,
            ),
          ),
        ),
      ],
    );
  }
}

class _RenameDialog extends StatefulWidget {
  const new(this.name);

  final String name;

  @override
  State<_RenameDialog> createState() => _RenameDialogState();
}

class _RenameDialogState extends State<_RenameDialog> {
  late final _name = TextEditingController(text: widget.name);
  bool _short = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return AlertDialog(
      title: Text(l10n.renameCenter),
      content: TextField(
        controller: _name,
        maxLength: 120,
        decoration: InputDecoration(
          labelText: l10n.centerNameLabel,
          errorText: _short ? l10n.nameTooShort : null,
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          onPressed: () {
            final name = _name.text.trim();
            if (name.length < 2) {
              setState(() => _short = true);
            } else {
              Navigator.pop(context, name);
            }
          },
          child: Text(l10n.save),
        ),
      ],
    );
  }
}

class _PlanDialog extends ConsumerStatefulWidget {
  const new(this.center);

  final CenterDetails center;

  @override
  ConsumerState<_PlanDialog> createState() => _PlanDialogState();
}

class _PlanDialogState extends ConsumerState<_PlanDialog> {
  late String? _planId = widget.center.planId;
  late final _discount = TextEditingController(
    text: percentText(widget.center.discountBp),
  );
  bool _busy = false;

  @override
  void dispose() {
    _discount.dispose();
    super.dispose();
  }

  Future<void> _save(String planId, int discountBp) async {
    setState(() => _busy = true);
    final result = await ref
        .read(adminRepositoryProvider)
        .setCenterPlan(
          widget.center.id,
          planId: planId,
          discountBp: discountBp,
        );
    if (!mounted) return;
    setState(() => _busy = false);
    final done = AppLocalizations.of(context).saved;
    if (reportResult(context, result, done)) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final plans = ref.watch(plansProvider);
    final discount = parsePercent(_discount.text);
    final planId = _planId;
    final ready = !_busy && planId != null && discount != null;
    return AlertDialog(
      title: Text(l10n.centerPlan),
      content: SingleChildScrollView(
        child: AsyncResultView(
          value: plans,
          onRetry: () => ref.invalidate(plansProvider),
          isEmpty: (list) => list.isEmpty,
          empty: EmptyView(message: l10n.noPlansYet),
          builder: (context, list) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              RadioGroup<String>(
                groupValue: planId,
                onChanged: (id) => setState(() => _planId = id),
                child: Column(
                  children: [
                    for (final p in list)
                      RadioListTile(value: p.id, title: Text(p.name)),
                  ],
                ),
              ),
              TextField(
                controller: _discount,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                inputFormatters: [
                  FilteringTextInputFormatter.allow(RegExp('[0-9.]')),
                ],
                textDirection: TextDirection.ltr,
                decoration: InputDecoration(
                  labelText: l10n.discountLabel,
                  errorText: discount == null ? l10n.discountRule : null,
                ),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 12),
              Text(l10n.fromNextMonth),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          onPressed: ready && plans.value is Ok
              ? () => _save(planId, discount)
              : null,
          child: Text(l10n.save),
        ),
      ],
    );
  }
}
