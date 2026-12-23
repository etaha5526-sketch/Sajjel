import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/core/security/platform_security.dart';
import 'package:centers_app/core/widgets/actions.dart';
import 'package:centers_app/core/widgets/data_page.dart';
import 'package:centers_app/core/widgets/paged_list.dart';
import 'package:centers_app/features/attendance/presentation/attendance_widgets.dart';
import 'package:centers_app/features/billing/domain/billing_models.dart';
import 'package:centers_app/features/billing/domain/billing_repository.dart';
import 'package:centers_app/features/billing/presentation/billing_providers.dart';
import 'package:centers_app/features/billing/presentation/invoice_view.dart';
import 'package:centers_app/features/payments/presentation/payment_providers.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

/// On the owner's home page while something is unpaid.
class BillingNote extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    return switch (ref.watch(billingDueProvider).value) {
      Ok(value: final due) when due.owes => Card(
        margin: EdgeInsets.zero,
        clipBehavior: Clip.antiAlias,
        child: ListTile(
          leading: Icon(due.overdue ? Icons.warning_amber : Icons.schedule),
          title: Text(l10n.billingTitle),
          subtitle: Text(dueText(l10n, due)),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => context.push(BillingRoutes.invoices),
        ),
      ),
      _ => const SizedBox.shrink(),
    };
  }
}

/// What the center used this month and what it owes the platform.
class BillingScreen extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    return SecureScreen(
      child: DataPage<BillingMonth>(
        title: l10n.billingTitle,
        value: ref.watch(billingMonthProvider),
        onRefresh: () => ref.invalidate(billingMonthProvider),
        builder: (context, m) => [
          if (m.due.owes)
            Card(
              margin: const EdgeInsets.all(16),
              child: ListTile(
                leading: Icon(
                  m.due.overdue ? Icons.warning_amber : Icons.schedule,
                ),
                title: Text(dueText(l10n, m.due)),
                subtitle: Text(l10n.billingLockNote(l10n.day(m.due.lockOn!))),
              ),
            ),
          ListTile(
            leading: const Icon(Icons.receipt_long),
            title: Text(l10n.invoicesTitle),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push(BillingRoutes.invoices),
          ),
          SectionTitle(l10n.billSoFar(l10n.monthName(m.month))),
          InfoTile(l10n.billCount, '${m.count}'),
          if (m.bill case final bill?) ...[
            InfoTile(l10n.centerPlan, bill.plan),
            for (final (label, value) in billLines(l10n, bill))
              InfoTile(label, value),
          ] else
            ListTile(title: Text(l10n.billNoPlan)),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(l10n.billHowCounted(m.issueDay)),
          ),
        ],
      ),
    );
  }
}

class InvoicesScreen extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    return SecureScreen(
      child: Scaffold(
        appBar: AppBar(title: Text(l10n.invoicesTitle)),
        body: SafeArea(
          child: PagedList<InvoiceRow>(
            pageSize: BillingRepository.pageSize,
            emptyMessage: l10n.noInvoices,
            load: (after) =>
                ref.read(billingRepositoryProvider).invoices(after: after),
            itemBuilder: (context, row) => InvoiceTile(
              row: row,
              onTap: () => context.push(BillingRoutes.invoice(row.id)),
            ),
          ),
        ),
      ),
    );
  }
}

class InvoiceScreen extends ConsumerWidget {
  const new({required this.id, super.key});

  final String id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final value = ref.watch(invoiceProvider(id));
    return SecureScreen(
      child: DataPage<Invoice>(
        title: switch (value.value) {
          Ok(:final value) => l10n.invoiceTitle(value.number),
          _ => l10n.invoicesTitle,
        },
        value: value,
        onRefresh: () => ref.invalidate(invoiceProvider(id)),
        actions: [
          if (value.value case Ok(:final value))
            ExportMenu(table: () => invoiceTable(l10n, value)),
        ],
        builder: (context, i) => [
          ...invoiceBody(context, ref, i),
          if (i.state != InvoiceState.paid)
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(l10n.billingLockNote(l10n.day(i.lockOn))),
            ),
        ],
      ),
    );
  }
}
