import 'package:centers_app/core/money/money.dart';
import 'package:centers_app/core/money/percent.dart';
import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/core/theme/app_accents.dart';
import 'package:centers_app/core/widgets/actions.dart';
import 'package:centers_app/core/widgets/data_page.dart';
import 'package:centers_app/core/widgets/form_dialog.dart';
import 'package:centers_app/core/widgets/icon_badge.dart';
import 'package:centers_app/features/catalog/domain/catalog_models.dart';
import 'package:centers_app/features/catalog/presentation/catalog_providers.dart';
import 'package:centers_app/features/centers/domain/center_models.dart';
import 'package:centers_app/features/centers/presentation/center_providers.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

/// Several subjects sold together, with each one's part of the price.
class PackagesScreen extends ConsumerWidget {
  const new({super.key});

  Future<void> _edit(
    BuildContext context,
    WidgetRef ref, [
    Package? package,
  ]) async {
    final l10n = AppLocalizations.of(context);
    final loaded = await ref.read(subjectsProvider.future);
    if (!context.mounted) return;
    final List<Subject> subjects;
    switch (loaded) {
      case Ok(:final value):
        subjects = value;
      case Err():
        reportResult(context, loaded, '');
        return;
    }
    var name = package?.name ?? '';
    var price = package?.price.inputText ?? '';
    var days = '${package?.validityDays ?? 30}';
    final shares = {
      for (final i in package?.items ?? const <PackageItem>[])
        i.subjectId: percentText(i.shareBp),
    };
    // A new key makes the share fields show the recalculated values.
    var generation = 0;
    void splitEvenly() {
      final parts = evenShares(shares.length);
      for (final (i, id) in shares.keys.toList().indexed) {
        shares[id] = percentText(parts[i]);
      }
      generation++;
    }

    int total() =>
        shares.values.fold(0, (sum, text) => sum + (parsePercent(text) ?? 0));

    final saved = await showFormDialog<void>(
      context,
      title: package == null ? l10n.addPackage : l10n.editPackage,
      conflict: l10n.packageExists,
      fields: (update) => [
        FormInput(
          label: l10n.planNameLabel,
          initial: name,
          validator: FormRules.length(l10n),
          onChanged: (v) => name = v,
        ),
        FormInput(
          label: l10n.tierPrice,
          initial: price,
          numeric: true,
          validator: FormRules.price(l10n),
          onChanged: (v) => price = v,
        ),
        FormInput(
          label: l10n.validityDaysLabel,
          initial: days,
          numeric: true,
          validator: FormRules.number(l10n, 1, 366),
          onChanged: (v) => days = v,
        ),
        Text(l10n.packageSplitHint),
        for (final s in subjects) ...[
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(s.title),
            value: shares.containsKey(s.id),
            onChanged: (on) => update(() {
              on ?? false ? shares[s.id] = '' : shares.remove(s.id);
              if (shares.isNotEmpty) splitEvenly();
            }),
          ),
          if (shares.containsKey(s.id))
            FormInput(
              key: ValueKey('${s.id}-$generation'),
              label: l10n.shareOf(s.name),
              initial: shares[s.id]!,
              numeric: true,
              validator: (v) =>
                  (parsePercent(v ?? '') ?? 0) == 0 ? l10n.shareRule : null,
              onChanged: (v) => update(() => shares[s.id] = v),
            ),
        ],
        FormField<void>(
          validator: (_) => shares.isEmpty
              ? l10n.packageNeedsSubject
              : total() != 10000
              ? l10n.splitRule
              : null,
          builder: (field) => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(l10n.splitTotal(percentText(total()))),
              if (field.errorText != null)
                Text(
                  field.errorText!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
            ],
          ),
        ),
        Text(l10n.priceChangeHint),
      ],
      save: () => ref
          .read(catalogRepositoryProvider)
          .savePackage(
            id: package?.id,
            name: name.trim(),
            price: Money.tryParse(price)!,
            validityDays: int.parse(days.trim()),
            items: [
              for (final e in shares.entries)
                (subjectId: e.key, shareBp: parsePercent(e.value)!),
            ],
          ),
    );
    if (saved != null) ref.invalidate(packagesProvider);
  }

  Future<void> _archive(
    BuildContext context,
    WidgetRef ref,
    Package package,
  ) async {
    final l10n = AppLocalizations.of(context);
    final sure = await confirmAction(
      context,
      title: l10n.archivePlan,
      body: l10n.removePackageBody(package.name),
      action: l10n.archivePlan,
    );
    if (!sure || !context.mounted) return;
    final result = await ref
        .read(catalogRepositoryProvider)
        .archivePackage(package.id);
    if (!context.mounted) return;
    if (reportResult(context, result, l10n.saved)) {
      ref.invalidate(packagesProvider);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final manage = canDo(ref, StaffPermission.catalogManage);
    final names = {
      for (final s in loadedOrEmpty(ref.watch(subjectsProvider))) s.id: s.title,
    };
    return DataPage<List<Package>>(
      title: l10n.packagesTitle,
      value: ref.watch(packagesProvider),
      onRefresh: () => ref
        ..invalidate(packagesProvider)
        ..invalidate(subjectsProvider),
      isEmpty: (packages) => packages.isEmpty,
      emptyMessage: l10n.noPackages,
      addLabel: l10n.addPackage,
      onAdd: manage ? () => _edit(context, ref) : null,
      builder: (context, packages) => [
        for (final p in packages)
          ListTile(
            leading: const IconBadge(Icons.inventory_2_rounded, AppAccent.gold),
            title: Text(p.name),
            subtitle: Text(
              [
                l10n.packageLine(
                  p.price.format(locale: l10n.localeName),
                  p.validityDays,
                ),
                for (final i in p.items)
                  '${names[i.subjectId] ?? ''} ${percentText(i.shareBp)}%',
              ].join(' · '),
            ),
            onTap: manage ? () => _edit(context, ref, p) : null,
            trailing: manage
                ? IconButton(
                    tooltip: l10n.archivePlan,
                    icon: const Icon(Icons.delete_outline),
                    onPressed: () => _archive(context, ref, p),
                  )
                : null,
          ),
      ],
    );
  }
}
