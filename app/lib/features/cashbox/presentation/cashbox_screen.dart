import 'package:centers_app/core/security/platform_security.dart';
import 'package:centers_app/core/theme/app_colors.dart';
import 'package:centers_app/core/widgets/actions.dart';
import 'package:centers_app/core/widgets/data_page.dart';
import 'package:centers_app/features/cashbox/domain/cash_models.dart';
import 'package:centers_app/features/cashbox/presentation/cash_providers.dart';
import 'package:centers_app/features/cashbox/presentation/entry_dialog.dart';
import 'package:centers_app/features/payments/presentation/payment_providers.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

/// What should be in the drawer now, and everything one does with it.
class CashboxScreen extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return SecureScreen(
      child: DataPage<CashToday>(
        title: l10n.cashboxTitle,
        value: ref.watch(cashTodayProvider),
        onRefresh: () => ref.invalidate(cashTodayProvider),
        builder: (context, box) => [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(l10n.cashExpectedNow, style: theme.textTheme.titleMedium),
                Text(
                  l10n.signed(box.drawer.expected),
                  style: theme.textTheme.headlineMedium,
                ),
              ],
            ),
          ),
          if (box.todayClosed)
            ListTile(
              leading: const Icon(Icons.lock),
              title: Text(l10n.cashTodayClosed),
              subtitle: Text(l10n.cashTodayClosedNote),
            )
          else if (box.waitingFrom case final from?)
            ListTile(
              leading: const Icon(
                Icons.warning_amber,
                color: AppColors.warning,
              ),
              title: Text(l10n.cashDaysWaiting(l10n.day(from))),
            ),
          DrawerTiles(box.drawer),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final (type, icon) in const [
                  (CashType.expense, Icons.remove),
                  (CashType.income, Icons.add),
                  (CashType.takeOut, Icons.output),
                  (CashType.putIn, Icons.input),
                ])
                  OutlinedButton.icon(
                    onPressed: () => addCashEntry(context, ref, box, type),
                    icon: Icon(icon),
                    label: Text(l10n.cashType(type)),
                  ),
                if (!box.todayClosed)
                  FilledButton.icon(
                    onPressed: () => context.push(CashRoutes.close),
                    icon: const Icon(Icons.lock),
                    label: Text(l10n.closeCashDay),
                  ),
              ],
            ),
          ),
          for (final (icon, title, route) in [
            (Icons.list_alt, l10n.cashEntriesTitle, CashRoutes.entries),
            (Icons.event_available, l10n.closedDaysTitle, CashRoutes.days),
            (Icons.assessment, l10n.cashReportTitle, CashRoutes.report),
          ])
            ListTile(
              leading: Icon(icon),
              title: Text(title),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => context.push(route),
            ),
        ],
      ),
    );
  }
}

/// How the expected cash came about.
class DrawerTiles extends StatelessWidget {
  const new(this.drawer, {super.key});

  final CashDrawer drawer;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Column(
      children: [
        InfoTile(l10n.cashOpening, l10n.money(drawer.opening)),
        InfoTile(l10n.cashIn, l10n.money(drawer.cashIn)),
        InfoTile(l10n.cashOut, l10n.money(drawer.cashOut)),
        if (!drawer.putIn.isZero)
          InfoTile(l10n.cashPutIn, l10n.money(drawer.putIn)),
        if (!drawer.takenOut.isZero)
          InfoTile(l10n.cashTakenOut, l10n.money(drawer.takenOut)),
        InfoTile(l10n.cashElectronic, l10n.money(drawer.electronic)),
      ],
    );
  }
}
