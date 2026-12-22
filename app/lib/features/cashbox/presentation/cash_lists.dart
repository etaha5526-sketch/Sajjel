import 'dart:async';

import 'package:centers_app/core/security/platform_security.dart';
import 'package:centers_app/core/widgets/actions.dart';
import 'package:centers_app/core/widgets/form_dialog.dart';
import 'package:centers_app/core/widgets/paged_list.dart';
import 'package:centers_app/features/attendance/domain/attendance_models.dart';
import 'package:centers_app/features/attendance/presentation/attendance_widgets.dart';
import 'package:centers_app/features/cashbox/domain/cash_models.dart';
import 'package:centers_app/features/cashbox/domain/cash_repository.dart';
import 'package:centers_app/features/cashbox/presentation/cash_providers.dart';
import 'package:centers_app/features/centers/presentation/center_providers.dart';
import 'package:centers_app/features/payments/presentation/payment_providers.dart';
import 'package:centers_app/features/teachers/presentation/teacher_providers.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

/// Every entry of a period, newest first, with who recorded it.
class CashEntriesScreen extends ConsumerStatefulWidget {
  const new({super.key});

  @override
  ConsumerState<CashEntriesScreen> createState() => _CashEntriesState();
}

class _CashEntriesState extends ConsumerState<CashEntriesScreen> {
  Period _period = (month: Month.of(centerToday()), range: null);
  CashKind? _kind;
  int _round = 0;

  Future<void> _undo(CashEntry e) async {
    final l10n = AppLocalizations.of(context);
    var reason = '';
    final done = await showFormDialog<void>(
      context,
      title: l10n.undoCashEntry,
      action: l10n.undoCashEntry,
      conflict: l10n.undoCashConflict,
      fields: (_) => [
        Text(
          l10n.undoCashBody(e.category ?? l10n.cashKind(e.kind), _amount(e)),
        ),
        ReasonInput(onChanged: (v) => reason = v),
      ],
      save: () => ref.read(cashRepositoryProvider).undo(e.id, reason.trim()),
    );
    if (done == null || !mounted) return;
    reportResult(context, done, l10n.cashUndone);
    moneyChanged(ref);
    setState(() => _round++);
  }

  String _amount(CashEntry e) =>
      AppLocalizations.of(context)
          .money(e.amount.isNegative ? -e.amount : e.amount);

  Widget _tile(BuildContext context, CashEntry e) {
    final l10n = AppLocalizations.of(context);
    final undone = e.undoneReason;
    final what = [
      l10n.cashKind(e.kind),
      ?e.category,
      ?e.student,
      ?e.teacher,
    ].join(' · ');
    return ListTile(
      leading: Icon(
        e.amount.isNegative ? Icons.arrow_upward : Icons.arrow_downward,
      ),
      title: Text(
        '${e.amount.isNegative ? l10n.moneyOut : l10n.moneyIn}: ${_amount(e)}',
        style: undone == null
            ? null
            : const TextStyle(decoration: TextDecoration.lineThrough),
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(e.undoes ? l10n.cashUndoOf(what) : what),
          Text(
            [
              l10n.day(e.day),
              l10n.method(e.method),
              if (e.receipt case final r?) l10n.receiptNumberLine(r),
            ].join(' · '),
          ),
          if (e.staff case final staff?) Text(l10n.cashStaff(staff)),
          if (e.note case final note?) Text(note),
          if (undone != null) Text(l10n.payoutUndone(undone)),
        ],
      ),
      trailing: e.canUndo && (e.mine || isOwner(ref))
          ? IconButton(
              tooltip: l10n.undoCashEntry,
              icon: const Icon(Icons.undo),
              onPressed: () => _undo(e),
            )
          : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final from = _period.from;
    // Money after today's close is dated tomorrow, maybe in the next month.
    final to = _period.range == null && _period.month.last == _lastOfToday
        ? _tomorrowOr(_period.to)
        : _period.to;
    return SecureScreen(
      child: Scaffold(
        appBar: AppBar(title: Text(l10n.cashEntriesTitle)),
        body: SafeArea(
          child: Column(
            children: [
              PeriodBar(
                period: _period,
                onChanged: (p) => setState(() => _period = p),
              ),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(
                  spacing: 8,
                  children: [
                    for (final kind in [null, ...CashKind.values])
                      ChoiceChip(
                        label: Text(
                          kind == null ? l10n.everyone : l10n.cashKind(kind),
                        ),
                        selected: kind == _kind,
                        onSelected: (_) => setState(() => _kind = kind),
                      ),
                  ],
                ),
              ),
              Expanded(
                child: PagedList<CashEntry>(
                  key: ValueKey((from, to, _kind, _round)),
                  pageSize: CashRepository.pageSize,
                  emptyMessage: l10n.noCashEntries,
                  load: (after) => ref
                      .read(cashRepositoryProvider)
                      .entries(from: from, to: to, kind: _kind, after: after),
                  itemBuilder: _tile,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  static String get _lastOfToday => Month.of(centerToday()).last;

  static String _tomorrowOr(String last) =>
      centerToday() == last ? Month.of(last).plus(1).first : last;
}

/// Closes, newest first, with what was taken back.
class ClosedDaysScreen extends ConsumerStatefulWidget {
  const new({super.key});

  @override
  ConsumerState<ClosedDaysScreen> createState() => _ClosedDaysState();
}

class _ClosedDaysState extends ConsumerState<ClosedDaysScreen> {
  final _list = GlobalKey<PagedListState<ClosedDay>>();

  Future<void> _reopen(ClosedDay d) async {
    final l10n = AppLocalizations.of(context);
    var reason = '';
    final done = await showFormDialog<void>(
      context,
      title: l10n.reopenCashDay,
      action: l10n.reopenCashDay,
      conflict: l10n.reopenConflict,
      fields: (_) => [
        Text(l10n.reopenBody(l10n.day(d.day))),
        ReasonInput(onChanged: (v) => reason = v),
      ],
      save: () => ref.read(cashRepositoryProvider).reopen(d.day, reason.trim()),
    );
    if (done == null || !mounted) return;
    reportResult(context, done, l10n.reopened);
    moneyChanged(ref);
    unawaited(_list.currentState?.refresh());
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final owner = isOwner(ref);
    return SecureScreen(
      child: Scaffold(
        appBar: AppBar(title: Text(l10n.closedDaysTitle)),
        body: SafeArea(
          child: PagedList<ClosedDay>(
            key: _list,
            pageSize: CashRepository.daysPageSize,
            emptyMessage: l10n.noClosedDays,
            load: (after) =>
                ref.read(cashRepositoryProvider).days(after: after),
            itemBuilder: (context, d) => ExpansionTile(
              leading: Icon(
                d.difference.isZero ? Icons.check_circle : Icons.warning_amber,
              ),
              title: Text(l10n.day(d.day)),
              subtitle: Text(l10n.cashDifference(d.difference)),
              children: [
                if (d.from != d.day)
                  ListTile(
                    title: Text(
                      l10n.closeCovers(l10n.day(d.from), l10n.day(d.day)),
                    ),
                  ),
                InfoTile(l10n.cashOpening, l10n.money(d.opening)),
                InfoTile(l10n.cashExpected, l10n.signed(d.expected)),
                InfoTile(l10n.cashCountedDone, l10n.money(d.counted)),
                InfoTile(l10n.cashElectronic, l10n.money(d.electronic)),
                ListTile(
                  title: Text(l10n.cashStaff(d.closedBy)),
                  subtitle: d.note == null ? null : Text(d.note!),
                ),
                for (final r in d.reopened)
                  ListTile(
                    leading: const Icon(Icons.lock_open),
                    title: Text(l10n.reopenedLine(r.by, r.reason)),
                    subtitle: Text(
                      l10n.reopenedFigures(
                        l10n.signed(r.expected),
                        l10n.money(r.counted),
                      ),
                    ),
                  ),
                if (owner && d.last)
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: OutlinedButton.icon(
                      onPressed: () => _reopen(d),
                      icon: const Icon(Icons.lock_open),
                      label: Text(l10n.reopenCashDay),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
