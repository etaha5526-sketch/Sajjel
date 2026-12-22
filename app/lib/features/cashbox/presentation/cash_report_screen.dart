import 'package:centers_app/core/export/table_export.dart';
import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/core/security/platform_security.dart';
import 'package:centers_app/core/widgets/actions.dart';
import 'package:centers_app/core/widgets/data_page.dart';
import 'package:centers_app/features/attendance/domain/attendance_models.dart';
import 'package:centers_app/features/attendance/presentation/attendance_widgets.dart';
import 'package:centers_app/features/cashbox/domain/cash_models.dart';
import 'package:centers_app/features/cashbox/presentation/cash_providers.dart';
import 'package:centers_app/features/payments/presentation/payment_providers.dart';
import 'package:centers_app/features/teachers/presentation/teacher_providers.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

/// Income, expenses and net of a month or any period up to a year.
class CashReportScreen extends ConsumerStatefulWidget {
  const new({super.key});

  @override
  ConsumerState<CashReportScreen> createState() => _CashReportState();
}

class _CashReportState extends ConsumerState<CashReportScreen> {
  Period _period = (month: Month.of(centerToday()), range: null);

  /// Section title and its lines, the same on screen and in the file.
  List<(String, List<(String, String)>)> _sections(CashReport r) {
    final l10n = AppLocalizations.of(context);
    final locale = l10n.localeName;
    String flow(CashLine d) =>
        l10n.cashFlow(l10n.money(d.income), l10n.money(d.expenses));
    return [
      (
        l10n.cashSummary,
        [
          (l10n.cashCollected, l10n.money(r.collected)),
          if (!r.returned.isZero) (l10n.cashReturned, l10n.money(r.returned)),
          (l10n.cashOtherIncome, l10n.money(r.otherIncome)),
          (l10n.cashExpenses, l10n.money(r.expenses)),
          (l10n.cashPayouts, l10n.money(r.payouts)),
          if (r.net.isNegative)
            (l10n.cashLoss, l10n.money(-r.net))
          else
            (l10n.cashNet, l10n.money(r.net)),
          if (!r.putIn.isZero) (l10n.cashPutIn, l10n.money(r.putIn)),
          if (!r.takenOut.isZero) (l10n.cashTakenOut, l10n.money(r.takenOut)),
          if (!r.difference.isZero)
            (l10n.cashDifferences, l10n.cashDifference(r.difference)),
        ],
      ),
      (
        l10n.byMethod,
        [
          for (final MapEntry(:key, :value) in r.methods.entries)
            (
              l10n.method(key),
              l10n.cashFlow(
                l10n.money(value.moneyIn),
                l10n.money(value.moneyOut),
              ),
            ),
        ],
      ),
      (
        l10n.byCategory,
        [
          for (final c in r.categories)
            ('${l10n.cashKind(c.kind)} · ${c.name}', l10n.money(c.amount)),
        ],
      ),
      (
        l10n.byStaff,
        [
          for (final s in r.staff)
            (
              s.name,
              l10n.cashFlow(l10n.money(s.moneyIn), l10n.money(s.moneyOut)),
            ),
        ],
      ),
      (
        r.byMonth ? l10n.byMonth : l10n.byDay,
        [
          for (final d in r.days)
            (
              r.byMonth
                  ? DateFormat.yMMMM(locale).format(DateTime.parse(d.day))
                  : l10n.day(d.day),
              flow(d),
            ),
        ],
      ),
    ];
  }

  ExportTable _table(CashReport r) {
    final l10n = AppLocalizations.of(context);
    return (
      title: l10n.cashReportTitle,
      subtitle: l10n.periodLine(l10n.day(_period.from), l10n.day(_period.to)),
      headers: [l10n.columnSection, l10n.columnItem, l10n.columnValue],
      rows: [
        for (final (section, lines) in _sections(r))
          for (final (label, value) in lines)
            [section, label, value.replaceAll('\n', ' · ')],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final provider = cashReportProvider((_period.from, _period.to));
    final value = ref.watch(provider);
    final report = switch (value.value) {
      Ok(:final value) => value,
      _ => null,
    };
    return SecureScreen(
      child: DataPage<CashReport>(
        title: l10n.cashReportTitle,
        value: value,
        onRefresh: () => ref.invalidate(provider),
        actions: [if (report != null) ExportMenu(table: () => _table(report))],
        header: PeriodBar(
          period: _period,
          onChanged: (p) => setState(() => _period = p),
        ),
        builder: (context, r) => [
          for (final (i, (section, lines)) in _sections(r).indexed)
            if (lines.isNotEmpty) ...[
              if (i > 0) SectionTitle(section),
              for (final (label, value) in lines) InfoTile(label, value),
            ],
        ],
      ),
    );
  }
}
