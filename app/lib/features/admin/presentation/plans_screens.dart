import 'dart:async';

import 'package:centers_app/core/error/failure.dart';
import 'package:centers_app/core/money/money.dart';
import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/core/widgets/async_result_view.dart';
import 'package:centers_app/features/admin/domain/admin_models.dart';
import 'package:centers_app/features/admin/presentation/admin_providers.dart';
import 'package:centers_app/features/admin/presentation/admin_widgets.dart';
import 'package:centers_app/features/auth/presentation/widgets/auth_form.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

/// What the platform charges the centers.
class PlansScreen extends ConsumerWidget {
  const new({super.key});

  Future<void> _edit(
    BuildContext context,
    WidgetRef ref, [
    PlatformPlan? plan,
  ]) async {
    final saved = await Navigator.of(
      context,
    ).push<bool>(MaterialPageRoute(builder: (_) => PlanFormScreen(plan: plan)));
    if (saved ?? false) ref.invalidate(plansProvider);
  }

  Future<void> _archive(
    BuildContext context,
    WidgetRef ref,
    PlatformPlan plan,
  ) async {
    final l10n = AppLocalizations.of(context);
    final sure = await confirmAction(
      context,
      title: l10n.archivePlan,
      body: l10n.archivePlanBody(plan.name),
      action: l10n.archivePlan,
    );
    if (!sure || !context.mounted) return;
    final result = await ref.read(adminRepositoryProvider).archivePlan(plan.id);
    if (!context.mounted) return;
    if (reportResult(context, result, l10n.saved)) {
      ref.invalidate(plansProvider);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context).languageCode;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.adminPlans)),
      floatingActionButton: FloatingActionButton.extended(
        icon: const Icon(Icons.add),
        label: Text(l10n.newPlan),
        onPressed: () => _edit(context, ref),
      ),
      body: AsyncResultView(
        value: ref.watch(plansProvider),
        onRetry: () => ref.invalidate(plansProvider),
        isEmpty: (plans) => plans.isEmpty,
        empty: Center(child: EmptyView(message: l10n.noPlansYet)),
        builder: (context, plans) => ListView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
          children: [
            for (final p in plans)
              Card(
                child: ListTile(
                  title: Text(p.name),
                  subtitle: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (final t in p.tiers)
                        Text(
                          t.above == 0
                              ? l10n.tierBase(t.unit.format(locale: locale))
                              : l10n.tierAbove(
                                  t.above,
                                  t.unit.format(locale: locale),
                                ),
                        ),
                      Text(l10n.planCenters(p.centers)),
                    ],
                  ),
                  trailing: p.centers > 0
                      ? null
                      : IconButton(
                          tooltip: l10n.archivePlan,
                          icon: const Icon(Icons.archive_outlined),
                          onPressed: () => _archive(context, ref, p),
                        ),
                  onTap: () => _edit(context, ref, p),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class PlanFormScreen extends ConsumerStatefulWidget {
  const new({this.plan, super.key});

  /// Null creates a new plan.
  final PlatformPlan? plan;

  @override
  ConsumerState<PlanFormScreen> createState() => _PlanFormState();
}

typedef _TierFields = ({
  TextEditingController above,
  TextEditingController unit,
});

class _PlanFormState extends ConsumerState<PlanFormScreen> {
  static const _maxTiers = 10;
  static const _maxPrice = Money.fromPounds(100000);

  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.plan?.name);
  late final TextEditingController _whatsapp = _money(
    widget.plan?.whatsapp ?? Money.zero,
  );
  late final TextEditingController _aiCall = _money(
    widget.plan?.aiCall ?? Money.zero,
  );
  late final List<_TierFields> _tiers = [
    for (final t in widget.plan?.tiers ?? const <PlanTier>[])
      (above: TextEditingController(text: '${t.above}'), unit: _money(t.unit)),
    if (widget.plan == null)
      (above: TextEditingController(text: '0'), unit: TextEditingController()),
  ];
  bool _busy = false;
  Failure? _failure;

  static TextEditingController _money(Money m) => TextEditingController(
    text: [
      '${m.piasters ~/ 100}',
      if (m.piasters % 100 != 0) (m.piasters % 100).toString().padLeft(2, '0'),
    ].join('.'),
  );

  @override
  void dispose() {
    for (final c in [
      _name,
      _whatsapp,
      _aiCall,
      for (final t in _tiers) ...[t.above, t.unit],
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy || !_form.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _failure = null;
    });
    final result = await ref
        .read(adminRepositoryProvider)
        .savePlan(
          id: widget.plan?.id,
          name: _name.text.trim(),
          tiers: [
            for (final t in _tiers)
              (
                above: int.parse(t.above.text),
                unit: Money.tryParse(t.unit.text)!,
              ),
          ],
          whatsapp: Money.tryParse(_whatsapp.text)!,
          aiCall: Money.tryParse(_aiCall.text)!,
        );
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (result case Err(:final failure)) _failure = failure;
    });
    if (result is Ok) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    String? price(String? v) {
      final m = Money.tryParse(v ?? '');
      return m == null || m.piasters > _maxPrice.piasters
          ? l10n.priceRule
          : null;
    }

    Widget money(TextEditingController c, String label) => TextFormField(
      controller: c,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      textDirection: TextDirection.ltr,
      decoration: InputDecoration(labelText: label),
      validator: price,
    );

    return AuthPage(
      title: widget.plan == null ? l10n.newPlan : l10n.editPlan,
      children: [
        Form(
          key: _form,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 16,
            children: [
              AuthTextField(
                controller: _name,
                label: l10n.planNameLabel,
                validator: (v) =>
                    (v ?? '').trim().length < 2 ? l10n.nameTooShort : null,
              ),
              Text(
                l10n.tiersTitle,
                style: Theme.of(context).textTheme.titleMedium,
              ),
              Text(l10n.tiersHint),
              for (final (i, t) in _tiers.indexed)
                if (i == 0)
                  money(t.unit, l10n.tierBasePrice)
                else
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 8,
                    children: [
                      Expanded(
                        child: AuthTextField(
                          controller: t.above,
                          label: l10n.tierAboveLabel,
                          digitsOnly: true,
                          textDirection: TextDirection.ltr,
                          validator: (v) {
                            final above = int.tryParse(v ?? '') ?? 0;
                            final before =
                                int.tryParse(_tiers[i - 1].above.text) ?? 0;
                            return above <= before || above > 10000000
                                ? l10n.tierAboveRule
                                : null;
                          },
                        ),
                      ),
                      Expanded(child: money(t.unit, l10n.tierPrice)),
                      IconButton(
                        tooltip: l10n.removeTier,
                        icon: const Icon(Icons.close),
                        onPressed: () => setState(() {
                          final removed = _tiers.removeAt(i);
                          // Their fields leave the tree after this frame.
                          WidgetsBinding.instance.addPostFrameCallback((_) {
                            removed.above.dispose();
                            removed.unit.dispose();
                          });
                        }),
                      ),
                    ],
                  ),
              if (_tiers.length < _maxTiers)
                TextButton.icon(
                  icon: const Icon(Icons.add),
                  label: Text(l10n.addTier),
                  onPressed: () => setState(
                    () => _tiers.add((
                      above: TextEditingController(),
                      unit: TextEditingController(),
                    )),
                  ),
                ),
              money(_whatsapp, l10n.whatsappPrice),
              money(_aiCall, l10n.aiCallPrice),
              if (widget.plan != null) Text(l10n.fromNextMonth),
              FailureText(_failure),
              SubmitButton(label: l10n.save, busy: _busy, onPressed: _submit),
            ],
          ),
        ),
      ],
    );
  }
}
