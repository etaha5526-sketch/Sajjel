import 'package:centers_app/core/money/money.dart';
import 'package:centers_app/core/money/percent.dart';
import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/core/theme/app_accents.dart';
import 'package:centers_app/core/theme/app_colors.dart';
import 'package:centers_app/core/uuid.dart';
import 'package:centers_app/core/widgets/actions.dart';
import 'package:centers_app/core/widgets/data_page.dart';
import 'package:centers_app/core/widgets/form_dialog.dart';
import 'package:centers_app/core/widgets/icon_badge.dart';
import 'package:centers_app/core/widgets/paged_list.dart';
import 'package:centers_app/core/widgets/stat_grid.dart';
import 'package:centers_app/features/admin/admin_router.dart';
import 'package:centers_app/features/admin/domain/admin_models.dart';
import 'package:centers_app/features/admin/domain/admin_repository.dart';
import 'package:centers_app/features/admin/presentation/admin_providers.dart';
import 'package:centers_app/features/attendance/domain/attendance_models.dart';
import 'package:centers_app/features/attendance/presentation/attendance_widgets.dart';
import 'package:centers_app/features/billing/domain/billing_models.dart';
import 'package:centers_app/features/billing/presentation/invoice_view.dart';
import 'package:centers_app/features/dashboards/presentation/pair_chart.dart';
import 'package:centers_app/features/payments/domain/payment_models.dart';
import 'package:centers_app/features/payments/presentation/collect_dialog.dart';
import 'package:centers_app/features/payments/presentation/payment_providers.dart';
import 'package:centers_app/features/teachers/presentation/teacher_providers.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:material_ui/material_ui.dart';

/// What the platform billed and collected, and who is late.
class AdminBillingScreen extends ConsumerWidget {
  const new({super.key});

  Future<void> _terms(
    BuildContext context,
    WidgetRef ref,
    BillingTerms now,
  ) async {
    final l10n = AppLocalizations.of(context);
    var issue = '${now.issueDay}';
    var due = '${now.dueDays}';
    var grace = '${now.graceDays}';
    final saved = await showFormDialog<void>(
      context,
      title: l10n.billingTermsTitle,
      fields: (_) => [
        Text(l10n.billingTermsHint),
        FormInput(
          label: l10n.issueDayLabel,
          helper: l10n.issueDayHint,
          initial: issue,
          numeric: true,
          validator: FormRules.number(l10n, 1, 28),
          onChanged: (v) => issue = v,
        ),
        FormInput(
          label: l10n.dueDaysLabel,
          initial: due,
          numeric: true,
          validator: FormRules.number(l10n, 1, 60),
          onChanged: (v) => due = v,
        ),
        FormInput(
          label: l10n.graceDaysLabel,
          initial: grace,
          numeric: true,
          validator: FormRules.number(l10n, 0, 90),
          onChanged: (v) => grace = v,
        ),
      ],
      save: () => ref.read(adminRepositoryProvider).setBillingTerms((
        issueDay: int.parse(issue.trim()),
        dueDays: int.parse(due.trim()),
        graceDays: int.parse(grace.trim()),
      )),
    );
    if (saved == null || !context.mounted) return;
    ref.invalidate(adminBillingProvider);
    reportResult(context, saved, l10n.saved);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    void reload() => ref.invalidate(adminBillingProvider);
    Future<void> open(String route) async {
      await context.push(route);
      reload();
    }

    return DataPage<PlatformRevenue>(
      title: l10n.platformBilling,
      value: ref.watch(adminBillingProvider),
      onRefresh: reload,
      builder: (context, r) => [
        Padding(
          padding: const EdgeInsets.all(16),
          child: StatGrid([
            (l10n.collectedThisMonth, l10n.money(r.collectedThisMonth)),
            (l10n.billedLastMonth, l10n.money(r.billedLastMonth)),
            (l10n.revenueUnpaid, l10n.money(r.unpaid)),
            (l10n.revenueOverdue, l10n.money(r.overdue)),
            (l10n.overdueCenters, '${r.overdueCenters}'),
            (l10n.centersWithoutPlan, '${r.withoutPlan}'),
          ]),
        ),
        ListTile(
          leading: const IconBadge(Icons.receipt_long_rounded, AppAccent.blue),
          title: Text(l10n.invoicesTitle),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => open(AdminRoutes.invoices),
        ),
        ListTile(
          leading: const IconBadge(
            Icons.stacked_bar_chart_rounded,
            AppAccent.gold,
          ),
          title: Text(l10n.centersUsage),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => open(AdminRoutes.usage),
        ),
        ListTile(
          leading: const IconBadge(
            Icons.edit_calendar_rounded,
            AppAccent.violet,
          ),
          title: Text(l10n.billingTermsTitle),
          subtitle: Text(
            l10n.billingTermsLine(
              r.terms.issueDay,
              r.terms.dueDays,
              r.terms.graceDays,
            ),
          ),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => _terms(context, ref, r.terms),
        ),
        if (r.toLock.isNotEmpty) ...[
          SectionTitle(l10n.graceOver),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text(l10n.graceOverHint),
          ),
          for (final c in r.toLock)
            ListTile(
              leading: const Icon(
                Icons.warning_amber,
                color: AppColors.warning,
              ),
              title: Text(c.name),
              subtitle: Text(
                l10n.invoiceLeftLine(l10n.money(c.due), l10n.day(c.dueOn)),
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => open(AdminRoutes.center(c.id)),
            ),
        ],
        SectionTitle(l10n.revenueByMonth),
        PairChart(
          byMonth: true,
          first: l10n.revenueBilled,
          second: l10n.revenueCollected,
          amount: (v) => l10n.money(Money.fromPiasters(v)),
          days: [
            for (final m in r.months)
              (
                day: m.month,
                first: m.billed.piasters,
                second: m.collected.piasters,
              ),
          ],
        ),
        for (final m in r.months.reversed)
          if (!m.billed.isZero || !m.collected.isZero)
            ListTile(
              title: Text(l10n.monthName(m.month)),
              subtitle: Text(
                l10n.revenueLine(
                  l10n.money(m.billed),
                  l10n.money(m.collected),
                  m.count,
                ),
              ),
            ),
      ],
    );
  }
}

/// Subscriptions and amount per center, of the running or an earlier month.
class UsageScreen extends ConsumerStatefulWidget {
  const new({super.key});

  @override
  ConsumerState<UsageScreen> createState() => _UsageState();
}

class _UsageState extends ConsumerState<UsageScreen> {
  Month _month = Month.of(centerToday());

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(l10n.centersUsage)),
      body: SafeArea(
        child: Column(
          children: [
            MonthBar(
              month: _month,
              onChanged: (m) => setState(() => _month = m),
            ),
            Expanded(
              child: PagedList<UsageRow>(
                key: ValueKey(_month.first),
                pageSize: AdminRepository.pageSize,
                load: (after) => ref
                    .read(adminRepositoryProvider)
                    .usage(_month.first, after: after),
                itemBuilder: (context, u) => ListTile(
                  title: Text(u.name),
                  subtitle: Text(
                    [
                      l10n.billSubscriptions(u.count),
                      if (u.messages > 0) l10n.billMessages(u.messages),
                      u.plan ?? l10n.noPlan,
                      if (u.discountBp > 0)
                        l10n.discountLine(percentText(u.discountBp)),
                      if (u.total != null && u.invoiceId == null)
                        l10n.notBilledYet,
                    ].join(' · '),
                  ),
                  trailing: u.total == null
                      ? null
                      : Text(
                          l10n.money(u.total!),
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                  onTap: () => context.push(
                    u.invoiceId == null
                        ? AdminRoutes.center(u.id)
                        : AdminRoutes.invoice(u.invoiceId!),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class AdminInvoicesScreen extends ConsumerStatefulWidget {
  const new({this.centerId, super.key});

  /// Null shows every center.
  final String? centerId;

  @override
  ConsumerState<AdminInvoicesScreen> createState() => _AdminInvoicesState();
}

class _AdminInvoicesState extends ConsumerState<AdminInvoicesScreen> {
  InvoiceState? _state;
  final _list = GlobalKey<PagedListState<InvoiceRow>>();

  void _filter(InvoiceState? state) {
    setState(() => _state = state);
    _list.currentState?.refresh().ignore();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(l10n.invoicesTitle)),
      body: SafeArea(
        child: Column(
          children: [
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.all(16),
              child: Row(
                spacing: 8,
                children: [
                  for (final s in [null, ...InvoiceState.values])
                    ChoiceChip(
                      label: Text(
                        s == null ? l10n.allInvoices : l10n.invoiceState(s),
                      ),
                      selected: s == _state,
                      onSelected: (_) => _filter(s),
                    ),
                ],
              ),
            ),
            Expanded(
              child: PagedList<InvoiceRow>(
                key: _list,
                pageSize: AdminRepository.pageSize,
                emptyMessage: l10n.noInvoices,
                load: (after) => ref
                    .read(adminRepositoryProvider)
                    .invoices(
                      state: _state,
                      centerId: widget.centerId,
                      after: after,
                    ),
                itemBuilder: (context, row) => InvoiceTile(
                  row: row,
                  onTap: () async {
                    await context.push(AdminRoutes.invoice(row.id));
                    await _list.currentState?.refresh();
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class AdminInvoiceScreen extends ConsumerWidget {
  const new({required this.id, super.key});

  final String id;

  Future<void> _pay(BuildContext context, WidgetRef ref, Invoice i) async {
    final l10n = AppLocalizations.of(context);
    final repo = ref.read(adminRepositoryProvider);
    // One id for the whole dialog: pressing again after a lost answer is safe.
    final request = newUuid();
    var amount = i.left.inputText;
    var method = PaymentMethod.bank;
    var note = '';
    final paid = await showFormDialog<void>(
      context,
      title: l10n.recordPayment,
      action: l10n.recordPayment,
      fields: (update) => [
        Text(
          l10n.recordPaymentHint(
            i.center,
            l10n.monthName(i.month),
            l10n.money(i.left),
          ),
        ),
        FormInput(
          label: l10n.amountLabel,
          initial: amount,
          numeric: true,
          validator: amountRule(l10n, i.left),
          onChanged: (v) => amount = v,
        ),
        MethodInput(value: method, onChanged: (m) => update(() => method = m)),
        FormInput(
          label: l10n.paymentNote,
          onChanged: (v) => note = v,
          validator: (v) =>
              (v ?? '').trim().length > 200 ? l10n.paymentNoteRule : null,
        ),
      ],
      save: () => repo.payInvoice(
        i.id,
        Money.tryParse(amount)!,
        method,
        requestId: request,
        note: note.trim(),
      ),
    );
    if (paid == null || !context.mounted) return;
    ref.invalidate(adminInvoiceProvider(id));
    reportResult(context, paid, l10n.saved);
  }

  Future<void> _extend(BuildContext context, WidgetRef ref, Invoice i) async {
    final l10n = AppLocalizations.of(context);
    final today = centerToday();
    final first = i.firstDueOn.compareTo(today) > 0 ? i.firstDueOn : today;
    var day = i.dueOn.compareTo(first) > 0 ? i.dueOn : first;
    var reason = '';
    Future<void> pick(StateSetter update) async {
      final picked = await showDatePicker(
        context: context,
        firstDate: DateTime.parse(first),
        lastDate: DateTime.parse(today).add(const Duration(days: 180)),
        initialDate: DateTime.parse(day),
      );
      if (picked != null) {
        update(() => day = DateFormat('yyyy-MM-dd', 'en').format(picked));
      }
    }

    final done = await showFormDialog<void>(
      context,
      title: l10n.extendInvoice,
      action: l10n.extendInvoice,
      conflict: l10n.extendInvoiceConflict,
      fields: (update) => [
        Text(l10n.extendInvoiceHint),
        OutlinedButton.icon(
          onPressed: () => pick(update),
          icon: const Icon(Icons.event),
          label: Text(l10n.day(day)),
        ),
        ReasonInput(onChanged: (v) => reason = v),
      ],
      save: () => ref
          .read(adminRepositoryProvider)
          .extendInvoice(i.id, day, reason.trim()),
    );
    if (done == null || !context.mounted) return;
    ref.invalidate(adminInvoiceProvider(id));
    reportResult(context, done, l10n.saved);
  }

  Future<void> _undo(
    BuildContext context,
    WidgetRef ref,
    Invoice i,
    InvoicePayment p,
  ) async {
    final l10n = AppLocalizations.of(context);
    var reason = '';
    final done = await showFormDialog<void>(
      context,
      title: l10n.undoPayment,
      action: l10n.undoPayment,
      conflict: l10n.undoPaymentConflict,
      fields: (_) => [
        Text(l10n.undoPaymentBody(l10n.money(p.amount), i.center)),
        ReasonInput(onChanged: (v) => reason = v),
      ],
      save: () => ref
          .read(adminRepositoryProvider)
          .undoInvoicePayment(p.id, reason.trim()),
    );
    if (done == null || !context.mounted) return;
    ref.invalidate(adminInvoiceProvider(id));
    reportResult(context, done, l10n.saved);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final value = ref.watch(adminInvoiceProvider(id));
    final invoice = switch (value.value) {
      Ok(:final value) => value,
      _ => null,
    };
    return DataPage<Invoice>(
      title: invoice == null
          ? l10n.invoicesTitle
          : l10n.invoiceTitle(invoice.number),
      value: value,
      onRefresh: () => ref.invalidate(adminInvoiceProvider(id)),
      actions: [
        if (invoice != null)
          ExportMenu(table: () => invoiceTable(l10n, invoice)),
      ],
      addLabel: l10n.recordPayment,
      onAdd: invoice == null || invoice.state == InvoiceState.paid
          ? null
          : () => _pay(context, ref, invoice),
      builder: (context, i) => [
        ...invoiceBody(context, ref, i, undo: (p) => _undo(context, ref, i, p)),
        if (i.state != InvoiceState.paid)
          ListTile(
            leading: const Icon(Icons.more_time),
            title: Text(l10n.extendInvoice),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _extend(context, ref, i),
          ),
        ListTile(
          leading: const Icon(Icons.store_outlined),
          title: Text(l10n.openCenter),
          subtitle: i.state == InvoiceState.overdue
              ? Text(l10n.graceUntil(l10n.day(i.lockOn)))
              : null,
          trailing: const Icon(Icons.chevron_right),
          onTap: () => context.push(AdminRoutes.center(i.centerId)),
        ),
      ],
    );
  }
}
