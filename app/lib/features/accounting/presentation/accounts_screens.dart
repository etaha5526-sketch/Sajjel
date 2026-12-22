import 'package:centers_app/core/money/money.dart';
import 'package:centers_app/core/security/platform_security.dart';
import 'package:centers_app/core/widgets/actions.dart';
import 'package:centers_app/core/widgets/data_page.dart';
import 'package:centers_app/features/accounting/domain/accounting_models.dart';
import 'package:centers_app/features/accounting/presentation/accounting_providers.dart';
import 'package:centers_app/features/attendance/domain/attendance_models.dart';
import 'package:centers_app/features/attendance/presentation/attendance_widgets.dart';
import 'package:centers_app/features/centers/presentation/center_providers.dart';
import 'package:centers_app/features/payments/presentation/payment_providers.dart';
import 'package:centers_app/features/teachers/presentation/teacher_providers.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

/// The center's month: what came in, whose it is, and every teacher's balance.
class CenterAccountsScreen extends ConsumerStatefulWidget {
  const new({super.key});

  @override
  ConsumerState<CenterAccountsScreen> createState() => _CenterAccountsState();
}

class _CenterAccountsState extends ConsumerState<CenterAccountsScreen> {
  Month _month = Month.of(centerToday());

  Future<void> _close(String month) async {
    final l10n = AppLocalizations.of(context);
    final sure = await confirmAction(
      context,
      title: l10n.closeMonth,
      body: l10n.closeMonthBody(_name(l10n, month)),
      action: l10n.closeMonth,
    );
    if (!sure || !mounted) return;
    final result = await ref
        .read(accountingRepositoryProvider)
        .closeMonth(month);
    if (!mounted) return;
    reportResult(
      context,
      result,
      l10n.monthClosedDone,
      conflict: l10n.closeMonthConflict,
    );
    moneyChanged(ref);
  }

  String _name(AppLocalizations l10n, String month) =>
      DateFormat.yMMMM(l10n.localeName).format(DateTime.parse(month));

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final provider = centerMonthProvider(_month.first);
    return SecureScreen(
      child: DataPage<CenterMonth>(
        title: l10n.accountsTitle,
        value: ref.watch(provider),
        onRefresh: () => ref.invalidate(provider),
        header: MonthBar(
          month: _month,
          onChanged: (m) => setState(() => _month = m),
        ),
        builder: (context, m) => [
          if (m.toClose case final month? when isOwner(ref))
            Card(
              margin: const EdgeInsets.all(16),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 8,
                  children: [
                    Text(
                      l10n.monthToClose(_name(l10n, month)),
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    Text(l10n.monthToCloseHint),
                    Align(
                      alignment: AlignmentDirectional.centerEnd,
                      child: OutlinedButton(
                        onPressed: () => _close(month),
                        child: Text(l10n.closeMonth),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          if (m.closed) const ClosedNote(),
          InfoTile(l10n.collectedLabel, l10n.money(m.collected)),
          InfoTile(l10n.teachersShareLabel, l10n.money(m.teachersShare)),
          InfoTile(l10n.centerDuesLabel, l10n.money(m.centerShare)),
          if (!m.pending.isZero)
            InfoTile(l10n.pendingShareLabel, l10n.money(m.pending)),
          InfoTile(l10n.paidOutLabel, l10n.money(m.paidOut)),
          InfoTile(l10n.owedLabel, l10n.money(m.owed)),
          SectionTitle(l10n.adminTeachers),
          if (m.teachers.isEmpty) ListTile(title: Text(l10n.noTeachersYet)),
          for (final t in m.teachers)
            _DuesTile(
              t,
              onTap: () => context.push(AccountingRoutes.teacher(t.id)),
            ),
        ],
      ),
    );
  }
}

/// The teacher's month in all his centers. Only his own money.
class MyDuesScreen extends ConsumerStatefulWidget {
  const new({super.key});

  @override
  ConsumerState<MyDuesScreen> createState() => _MyDuesState();
}

class _MyDuesState extends ConsumerState<MyDuesScreen> {
  Month _month = Month.of(centerToday());

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final provider = myDuesProvider(_month.first);
    return SecureScreen(
      child: DataPage<MyDues>(
        title: l10n.myAccountsTitle,
        value: ref.watch(provider),
        onRefresh: () => ref.invalidate(provider),
        header: MonthBar(
          month: _month,
          onChanged: (m) => setState(() => _month = m),
        ),
        isEmpty: (d) => d.centers.isEmpty,
        emptyMessage: l10n.noMyCenters,
        builder: (context, d) => [
          InfoTile(l10n.myShareLabel, l10n.money(d.dues)),
          InfoTile(l10n.receivedLabel, l10n.money(d.paid)),
          BalanceTile(d.balance, self: true),
          SectionTitle(l10n.myCenters),
          for (final c in d.centers)
            _DuesTile(
              c,
              self: true,
              onTap: () => context.push(AccountingRoutes.mineIn(c.id)),
            ),
        ],
      ),
    );
  }
}

/// Says that a closed month's figures are final.
class ClosedNote extends StatelessWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context) => ListTile(
    leading: const Icon(Icons.lock),
    title: Text(AppLocalizations.of(context).monthClosedNote),
  );
}

/// What he is owed today; below zero, in words, what he owes.
class BalanceTile extends StatelessWidget {
  const new(this.balance, {required this.self, super.key});

  final Money balance;

  /// The teacher himself is reading.
  final bool self;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return InfoTile(switch ((balance.isNegative, self)) {
      (false, false) => l10n.balanceLabel,
      (false, true) => l10n.myBalanceLabel,
      (true, false) => l10n.overpaidLabel,
      (true, true) => l10n.myOverpaidLabel,
    }, l10n.money(balance.isNegative ? -balance : balance));
  }
}

class _DuesTile extends StatelessWidget {
  const new(this.line, {required this.onTap, this.self = false});

  final DuesLine line;
  final VoidCallback onTap;
  final bool self;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final (dues, paid) = (l10n.money(line.dues), l10n.money(line.paid));
    final balance = line.balance;
    return ListTile(
      title: Text(line.name),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            self
                ? l10n.myMonthLine(dues, paid)
                : l10n.teacherMonthLine(dues, paid),
          ),
          Text(
            !balance.isNegative
                ? l10n.balanceLine(l10n.money(balance))
                : self
                ? l10n.myOverpaidLine(l10n.money(-balance))
                : l10n.overpaidLine(l10n.money(-balance)),
            style: Theme.of(context).textTheme.titleSmall,
          ),
          if (line.waiting) Text(l10n.shareWaitingNote),
          if (line.left) StatusMark(l10n.leftCenterMark),
        ],
      ),
      trailing: const Icon(Icons.chevron_right),
      onTap: onTap,
    );
  }
}
