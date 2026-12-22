import 'package:centers_app/core/money/money.dart';
import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/core/widgets/actions.dart';
import 'package:centers_app/core/widgets/data_page.dart';
import 'package:centers_app/core/widgets/form_dialog.dart';
import 'package:centers_app/features/catalog/domain/catalog_models.dart';
import 'package:centers_app/features/catalog/domain/catalog_repository.dart';
import 'package:centers_app/features/catalog/presentation/catalog_providers.dart';
import 'package:centers_app/features/catalog/presentation/schedule_text.dart';
import 'package:centers_app/features/catalog/presentation/subjects_screen.dart';
import 'package:centers_app/features/centers/domain/center_models.dart';
import 'package:centers_app/features/centers/presentation/center_providers.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

String priceLabel(AppLocalizations l10n, SubjectPrice p) => switch (p.model) {
  PriceModel.monthly => l10n.priceMonthly,
  PriceModel.perSession => l10n.pricePerSession,
  PriceModel.sessionBundle => l10n.priceBundle(
    p.sessions ?? 0,
    p.validityDays ?? 0,
  ),
};

/// Prices, groups and weekly times of one subject.
class SubjectScreen extends ConsumerWidget {
  const new({required this.id, super.key});

  final String id;

  CatalogRepository _repo(WidgetRef ref) => ref.read(catalogRepositoryProvider);

  void _reload(WidgetRef ref) => ref
    ..invalidate(subjectProvider(id))
    ..invalidate(subjectsProvider);

  Future<void> _run(
    BuildContext context,
    WidgetRef ref,
    Future<Result<void>> Function() change, {
    String? conflict,
  }) async {
    final done = AppLocalizations.of(context).saved;
    final result = await change();
    if (!context.mounted) return;
    if (reportResult(context, result, done, conflict: conflict)) _reload(ref);
  }

  Future<void> _price(
    BuildContext context,
    WidgetRef ref, [
    SubjectPrice? old,
  ]) async {
    final l10n = AppLocalizations.of(context);
    var model = old?.model ?? PriceModel.monthly;
    var amount = old == null ? '' : old.amount.inputText;
    var sessions = '${old?.sessions ?? 8}';
    var days = '${old?.validityDays ?? 45}';
    final saved = await showFormDialog<void>(
      context,
      title: old == null ? l10n.addPrice : priceLabel(l10n, old),
      fields: (update) => [
        if (old == null)
          DropdownButtonFormField<PriceModel>(
            initialValue: model,
            isExpanded: true,
            decoration: InputDecoration(labelText: l10n.priceModelLabel),
            items: [
              for (final m in PriceModel.values)
                DropdownMenuItem(
                  value: m,
                  child: Text(switch (m) {
                    PriceModel.monthly => l10n.priceMonthly,
                    PriceModel.sessionBundle => l10n.priceBundleModel,
                    PriceModel.perSession => l10n.pricePerSession,
                  }),
                ),
            ],
            onChanged: (m) => update(() => model = m ?? model),
          ),
        if (model == PriceModel.sessionBundle) ...[
          if (old == null)
            FormInput(
              label: l10n.sessionsCountLabel,
              initial: sessions,
              numeric: true,
              validator: FormRules.number(l10n, 1, 200),
              onChanged: (v) => sessions = v,
            ),
          FormInput(
            label: l10n.validityDaysLabel,
            initial: days,
            numeric: true,
            validator: FormRules.number(l10n, 1, 366),
            onChanged: (v) => days = v,
          ),
        ],
        FormInput(
          label: l10n.tierPrice,
          initial: amount,
          numeric: true,
          validator: FormRules.price(l10n),
          onChanged: (v) => amount = v,
        ),
        Text(l10n.priceChangeHint),
      ],
      save: () {
        final bundle = model == PriceModel.sessionBundle;
        return _repo(ref).setPrice(
          id,
          SubjectPrice(
            model: model,
            amount: Money.tryParse(amount)!,
            sessions: bundle ? int.parse(sessions.trim()) : null,
            validityDays: bundle ? int.parse(days.trim()) : null,
          ),
        );
      },
    );
    if (saved != null) _reload(ref);
  }

  Future<void> _removePrice(
    BuildContext context,
    WidgetRef ref,
    SubjectPrice price,
  ) async {
    final l10n = AppLocalizations.of(context);
    final sure = await confirmAction(
      context,
      title: l10n.removePrice,
      body: l10n.removePriceBody(priceLabel(l10n, price)),
      action: l10n.removePrice,
    );
    if (!sure || !context.mounted) return;
    await _run(context, ref, () => _repo(ref).removePrice(id, price));
  }

  Future<void> _group(
    BuildContext context,
    WidgetRef ref, [
    SubjectGroup? group,
  ]) async {
    final l10n = AppLocalizations.of(context);
    var name = group?.name ?? '';
    final saved = await showFormDialog<void>(
      context,
      title: group == null ? l10n.addGroup : l10n.renameGroup,
      conflict: l10n.groupExists,
      fields: (_) => [
        FormInput(
          label: l10n.groupNameLabel,
          initial: name,
          validator: FormRules.length(l10n, min: 1),
          onChanged: (v) => name = v,
        ),
      ],
      save: () => _repo(ref).saveGroup(id, name.trim(), id: group?.id),
    );
    if (saved != null) _reload(ref);
  }

  Future<void> _archiveGroup(
    BuildContext context,
    WidgetRef ref,
    SubjectGroup group,
  ) async {
    final l10n = AppLocalizations.of(context);
    final sure = await confirmAction(
      context,
      title: l10n.removeGroup,
      body: l10n.removeGroupBody(group.name),
      action: l10n.removeGroup,
    );
    if (!sure || !context.mounted) return;
    await _run(
      context,
      ref,
      () => _repo(ref).archiveGroup(group.id),
      conflict: l10n.groupHasStudents,
    );
  }

  Future<void> _slot(
    BuildContext context,
    WidgetRef ref,
    Subject subject,
  ) async {
    final l10n = AppLocalizations.of(context);
    var weekday = weekOrder.first;
    var time = '16:00';
    var minutes = '120';
    String? group;
    final saved = await showFormDialog<bool>(
      context,
      title: l10n.addSlot,
      conflict: l10n.slotOverlaps,
      fields: (update) => [
        DropdownButtonFormField<int>(
          initialValue: weekday,
          decoration: InputDecoration(labelText: l10n.dayLabel),
          items: [
            for (final d in weekOrder)
              DropdownMenuItem(value: d, child: Text(weekdayName(l10n, d))),
          ],
          onChanged: (v) => weekday = v ?? weekday,
        ),
        TimeInput(value: time, onChanged: (v) => update(() => time = v)),
        FormInput(
          label: l10n.minutesLabel,
          initial: minutes,
          numeric: true,
          validator: FormRules.number(l10n, 15, 480),
          onChanged: (v) => minutes = v,
        ),
        if (subject.groups.isNotEmpty)
          DropdownButtonFormField<String?>(
            initialValue: group,
            isExpanded: true,
            decoration: InputDecoration(labelText: l10n.groupLabel),
            items: [
              DropdownMenuItem(child: Text(l10n.wholeSubject)),
              for (final g in subject.groups)
                DropdownMenuItem(value: g.id, child: Text(g.name)),
            ],
            onChanged: (v) => group = v,
          ),
      ],
      save: () => _repo(ref).addSlot(
        id,
        weekday: weekday,
        startsAt: time,
        minutes: int.parse(minutes.trim()),
        groupId: group,
      ),
    );
    if (saved == null) return;
    _reload(ref);
    if (saved.value && context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(l10n.teacherBusy)));
    }
  }

  Future<void> _archive(
    BuildContext context,
    WidgetRef ref,
    Subject subject,
  ) async {
    final l10n = AppLocalizations.of(context);
    final sure = await confirmAction(
      context,
      title: l10n.removeSubject,
      body: l10n.removeSubjectBody(subject.title),
      action: l10n.removeSubject,
    );
    if (!sure || !context.mounted) return;
    final result = await _repo(ref).archiveSubject(id);
    if (!context.mounted) return;
    if (reportResult(
      context,
      result,
      l10n.saved,
      conflict: l10n.subjectInPackage,
    )) {
      ref.invalidate(subjectsProvider);
      context.pop();
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final value = ref.watch(subjectProvider(id));
    final teachers = loadedOrEmpty(ref.watch(centerTeachersProvider));
    final manage = canDo(ref, StaffPermission.catalogManage);
    final subject = switch (value.value) {
      Ok(:final value) => value,
      _ => null,
    };
    return DataPage<Subject>(
      title: subject?.title ?? l10n.subjectTitle,
      value: value,
      onRefresh: () => _reload(ref),
      actions: [
        if (manage && subject != null)
          PopupMenuButton<VoidCallback>(
            onSelected: (run) => run(),
            itemBuilder: (_) => [
              PopupMenuItem(
                value: () async {
                  if (await editSubject(context, ref, subject) != null) {
                    ref.invalidate(subjectProvider(id));
                  }
                },
                child: Text(l10n.editSubject),
              ),
              PopupMenuItem(
                value: () => _archive(context, ref, subject),
                child: Text(l10n.removeSubject),
              ),
            ],
          ),
      ],
      builder: (context, s) => [
        if (s.teacherId == null || teacherName(teachers, s.teacherId) != null)
          InfoTile(
            l10n.roleTeacher,
            teacherName(teachers, s.teacherId) ?? l10n.noTeacherYet,
          ),
        SectionTitle(l10n.pricesTitle),
        if (s.prices.isEmpty) ListTile(title: Text(l10n.noPricesYet)),
        for (final p in s.prices)
          ListTile(
            title: Text(priceLabel(l10n, p)),
            subtitle: Text(p.amount.format(locale: l10n.localeName)),
            onTap: manage ? () => _price(context, ref, p) : null,
            trailing: manage
                ? _Remove(
                    label: l10n.removePrice,
                    onPressed: () => _removePrice(context, ref, p),
                  )
                : null,
          ),
        if (manage) _Add(l10n.addPrice, () => _price(context, ref)),
        SectionTitle(l10n.groupsTitle),
        if (s.groups.isEmpty) ListTile(title: Text(l10n.noGroups)),
        for (final g in s.groups)
          ListTile(
            title: Text(g.name),
            onTap: manage ? () => _group(context, ref, g) : null,
            trailing: manage
                ? _Remove(
                    label: l10n.removeGroup,
                    onPressed: () => _archiveGroup(context, ref, g),
                  )
                : null,
          ),
        if (manage) _Add(l10n.addGroup, () => _group(context, ref)),
        SectionTitle(l10n.timetableTitle),
        if (s.slots.isEmpty) ListTile(title: Text(l10n.noSlots)),
        for (final slot in s.slots)
          ListTile(
            title: Text(slotText(l10n, slot)),
            subtitle: Text(s.groupName(slot.groupId) ?? l10n.wholeSubject),
            trailing: manage
                ? _Remove(
                    label: l10n.removeSlot,
                    onPressed: () => _run(
                      context,
                      ref,
                      () => _repo(ref).removeSlot(slot.id),
                    ),
                  )
                : null,
          ),
        if (manage) _Add(l10n.addSlot, () => _slot(context, ref, s)),
      ],
    );
  }
}

class _Remove extends StatelessWidget {
  const new({required this.label, required this.onPressed});

  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: label,
    icon: const Icon(Icons.delete_outline),
    onPressed: onPressed,
  );
}

class _Add extends StatelessWidget {
  const new(this.label, this.onPressed);

  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Align(
    alignment: AlignmentDirectional.centerStart,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: TextButton.icon(
        icon: const Icon(Icons.add),
        label: Text(label),
        onPressed: onPressed,
      ),
    ),
  );
}
