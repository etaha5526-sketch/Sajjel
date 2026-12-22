import 'package:centers_app/core/money/money.dart';
import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/core/security/platform_security.dart';
import 'package:centers_app/core/widgets/actions.dart';
import 'package:centers_app/core/widgets/data_page.dart';
import 'package:centers_app/core/widgets/form_dialog.dart';
import 'package:centers_app/features/cashbox/domain/cash_models.dart';
import 'package:centers_app/features/cashbox/presentation/cash_providers.dart';
import 'package:centers_app/features/cashbox/presentation/cashbox_screen.dart';
import 'package:centers_app/features/payments/presentation/payment_providers.dart';
import 'package:centers_app/features/teachers/presentation/teacher_providers.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

/// Counting the drawer at the end of a day: expected, counted, difference.
class CloseDayScreen extends ConsumerStatefulWidget {
  const new({super.key});

  @override
  ConsumerState<CloseDayScreen> createState() => _CloseDayState();
}

class _CloseDayState extends ConsumerState<CloseDayScreen> {
  final _form = GlobalKey<FormState>();
  final String _today = centerToday();
  late String _day = _today;
  String _counted = '';
  String _note = '';
  bool _busy = false;

  String get _yesterday => DateFormat('yyyy-MM-dd', 'en').format(
    DateTime.parse('${_today}T00:00:00Z').subtract(const Duration(days: 1)),
  );

  Future<void> _close(Money expected) async {
    if (_busy || !_form.currentState!.validate()) return;
    final l10n = AppLocalizations.of(context);
    final counted = Money.tryParse(_counted)!;
    final sure = await confirmAction(
      context,
      title: l10n.closeCashDay,
      body: l10n.closeCashDayBody(
        l10n.day(_day),
        l10n.money(counted),
        l10n.cashDifference(counted - expected),
      ),
      action: l10n.closeCashDay,
    );
    if (!sure || !mounted) return;
    setState(() => _busy = true);
    final result = await ref
        .read(cashRepositoryProvider)
        .close(
          _day,
          expected: expected,
          counted: counted,
          note: _note.trim().isEmpty ? null : _note.trim(),
        );
    if (!mounted) return;
    setState(() => _busy = false);
    // After a refusal too: the figures have changed.
    moneyChanged(ref);
    if (reportResult(
      context,
      result,
      l10n.cashDayClosed,
      conflict: l10n.closeCashConflict,
    )) {
      Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final provider = closePreviewProvider(_day);
    final box = switch (ref.watch(cashTodayProvider).value) {
      Ok(:final value) => value,
      _ => null,
    };
    final offerYesterday =
        box?.waitingFrom != null && box!.openFrom.compareTo(_yesterday) <= 0;
    final counted = Money.tryParse(_counted);
    return SecureScreen(
      child: DataPage<CashDrawer>(
        title: l10n.closeCashDay,
        value: ref.watch(provider),
        onRefresh: () => ref.invalidate(provider),
        header: offerYesterday
            ? Wrap(
                spacing: 8,
                children: [
                  for (final (day, label) in [
                    (_today, l10n.todayLabel),
                    (_yesterday, l10n.yesterdayLabel),
                  ])
                    ChoiceChip(
                      label: Text(label),
                      selected: _day == day,
                      onSelected: (_) => setState(() => _day = day),
                    ),
                ],
              )
            : null,
        builder: (context, drawer) => [
          if (box?.waitingFrom case final from? when from != _day)
            ListTile(
              leading: const Icon(Icons.info_outline),
              title: Text(l10n.closeCovers(l10n.day(from), l10n.day(_day))),
            ),
          DrawerTiles(drawer),
          const Divider(),
          InfoTile(l10n.cashExpected, l10n.signed(drawer.expected)),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Form(
              key: _form,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 12,
                children: [
                  FormInput(
                    label: l10n.cashCounted,
                    helper: l10n.cashCountedHint,
                    numeric: true,
                    validator: FormRules.price(l10n),
                    onChanged: (v) => setState(() => _counted = v),
                  ),
                  if (counted != null)
                    Semantics(
                      liveRegion: true,
                      child: Text(
                        l10n.cashDifference(counted - drawer.expected),
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                  FormInput(
                    label: l10n.payNoteLabel,
                    validator: (v) {
                      final text = (v ?? '').trim();
                      if (text.length > 200) return l10n.payNoteTooLong;
                      final needed =
                          counted != null && counted != drawer.expected;
                      return (needed || text.isNotEmpty) && text.length < 3
                          ? l10n.cashNoteNeeded
                          : null;
                    },
                    onChanged: (v) => _note = v,
                  ),
                  FilledButton.icon(
                    onPressed: _busy ? null : () => _close(drawer.expected),
                    icon: const Icon(Icons.lock),
                    label: Text(l10n.closeCashDay),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
