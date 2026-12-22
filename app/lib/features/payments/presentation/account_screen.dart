import 'package:centers_app/core/security/platform_security.dart';
import 'package:centers_app/core/theme/app_colors.dart';
import 'package:centers_app/core/widgets/actions.dart';
import 'package:centers_app/core/widgets/data_page.dart';
import 'package:centers_app/core/widgets/form_dialog.dart';
import 'package:centers_app/features/centers/domain/center_models.dart';
import 'package:centers_app/features/centers/presentation/center_providers.dart';
import 'package:centers_app/features/payments/domain/payment_models.dart';
import 'package:centers_app/features/payments/presentation/collect_dialog.dart';
import 'package:centers_app/features/payments/presentation/payment_providers.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

/// What a student has and owes. With no [id] it is the signed-in student, who
/// only reads.
class AccountScreen extends ConsumerWidget {
  const new({this.id, super.key});

  final String? id;

  Future<void> _cancel(
    BuildContext context,
    WidgetRef ref,
    Subscription s,
  ) async {
    final l10n = AppLocalizations.of(context);
    final door = s.kind == SubscriptionKind.perSession;
    final title = door ? l10n.forgiveSession : l10n.cancelSubscription;
    var reason = '';
    final done = await showFormDialog<void>(
      context,
      title: title,
      action: title,
      fields: (_) => [
        Text(
          door
              ? l10n.forgiveSessionBody(
                  s.title,
                  l10n.day(s.startsOn),
                  l10n.money(s.due),
                )
              : l10n.cancelSubscriptionBody(s.title, l10n.money(s.due)),
        ),
        FormInput(
          label: l10n.reasonLabel,
          validator: (v) =>
              (v ?? '').trim().length < 3 ? l10n.reasonRule : null,
          onChanged: (v) => reason = v,
        ),
      ],
      save: () => ref
          .read(paymentRepositoryProvider)
          .cancelSubscription(s.id, reason.trim()),
    );
    if (done == null || !context.mounted) return;
    moneyChanged(ref);
    reportResult(context, done, l10n.saved);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final staff = id != null;
    final collect = staff && canDo(ref, StaffPermission.paymentsCollect);
    final cancel = staff && canDo(ref, StaffPermission.paymentsVoid);
    return SecureScreen(
      child: DataPage<StudentAccount>(
        title: staff ? l10n.accountTitle : l10n.myAccount,
        value: ref.watch(accountProvider(id)),
        onRefresh: () => ref.invalidate(accountProvider(id)),
        builder: (context, a) {
          final theme = Theme.of(context);
          final unpaid = [
            for (final s in a.subscriptions)
              if (!s.due.isZero) s,
          ];
          final owned = [
            for (final s in a.subscriptions)
              if (s.kind != SubscriptionKind.perSession) s,
          ];
          Widget card(Subscription s, {bool money = false}) =>
              _SubscriptionCard(
                s,
                actions: [
                  if (money && collect)
                    FilledButton.tonal(
                      onPressed: () => collectMoney(
                        context,
                        ref,
                        studentId: a.studentId,
                        name: a.name,
                        due: s.due,
                        subscription: s,
                      ),
                      child: Text(l10n.collectPart),
                    ),
                  if (cancel &&
                      s.state != SubscriptionState.cancelled &&
                      s.paid.isZero)
                    TextButton(
                      onPressed: () => _cancel(context, ref, s),
                      child: Text(
                        s.kind == SubscriptionKind.perSession
                            ? l10n.forgiveSession
                            : l10n.cancelSubscription,
                      ),
                    ),
                ],
              );
          return [
            Card(
              margin: const EdgeInsets.all(16),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 8,
                  children: [
                    if (staff)
                      Text(
                        '${a.name} · ${a.number}',
                        style: theme.textTheme.titleLarge,
                      ),
                    Text(
                      switch ((a.due.isZero, staff)) {
                        (true, true) => l10n.owesNothing,
                        (true, false) => l10n.iOweNothing,
                        (false, true) => l10n.owes(l10n.money(a.due)),
                        (false, false) => l10n.iOwe(l10n.money(a.due)),
                      },
                      style: theme.textTheme.headlineSmall?.copyWith(
                        color: a.due.isZero
                            ? AppColors.success
                            : theme.colorScheme.error,
                      ),
                    ),
                    if (collect && !a.due.isZero)
                      FilledButton.icon(
                        onPressed: () => collectMoney(
                          context,
                          ref,
                          studentId: a.studentId,
                          name: a.name,
                          due: a.due,
                        ),
                        icon: const Icon(Icons.payments),
                        label: Text(l10n.collectDues),
                      ),
                    if (collect && !a.archived)
                      OutlinedButton.icon(
                        onPressed: () =>
                            context.push(PaymentRoutes.sell(a.studentId)),
                        icon: const Icon(Icons.add),
                        label: Text(l10n.newSubscription),
                      ),
                  ],
                ),
              ),
            ),
            ListTile(
              leading: const Icon(Icons.receipt_long),
              title: Text(l10n.receiptsTitle),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => context.push(
                staff
                    ? PaymentRoutes.receiptsOf(a.studentId)
                    : PaymentRoutes.receipts,
              ),
            ),
            if (unpaid.isNotEmpty) ...[
              SectionTitle(l10n.unpaidTitle),
              for (final s in unpaid) card(s, money: true),
            ],
            SectionTitle(l10n.subscriptionsTitle),
            if (owned.isEmpty) ListTile(title: Text(l10n.noSubscriptions)),
            for (final s in owned)
              if (s.due.isZero) card(s),
          ];
        },
      ),
    );
  }
}

String stateText(AppLocalizations l10n, SubscriptionState s) => switch (s) {
  SubscriptionState.live => l10n.stateLive,
  SubscriptionState.upcoming => l10n.stateUpcoming,
  SubscriptionState.ended => l10n.stateEnded,
  SubscriptionState.usedUp => l10n.stateUsedUp,
  SubscriptionState.cancelled => l10n.stateCancelled,
};

class _SubscriptionCard extends StatelessWidget {
  const new(this.s, {required this.actions});

  final Subscription s;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final door = s.kind == SubscriptionKind.perSession;
    final (icon, color) = switch (s.state) {
      _ when door => (Icons.event_available, theme.colorScheme.outline),
      SubscriptionState.live when s.ending => (
        Icons.hourglass_bottom,
        theme.colorScheme.error,
      ),
      SubscriptionState.live => (Icons.check_circle, AppColors.success),
      SubscriptionState.upcoming => (Icons.schedule, AppColors.primary),
      SubscriptionState.cancelled => (Icons.block, theme.colorScheme.error),
      _ => (Icons.history, theme.colorScheme.outline),
    };
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 4,
          children: [
            Row(
              spacing: 8,
              children: [
                Icon(icon, color: color),
                Expanded(
                  child: Text(s.title, style: theme.textTheme.titleMedium),
                ),
                if (!door)
                  Text(s.ending ? l10n.endingMark : stateText(l10n, s.state)),
              ],
            ),
            if (door)
              Text(l10n.doorSession(l10n.day(s.startsOn)))
            else
              Text(l10n.periodRange(l10n.day(s.startsOn), l10n.day(s.endsOn))),
            if (s.subjects case final subjects?) Text(subjects),
            if (!door && s.sessionsTotal != null)
              Text(l10n.sessionsOf(s.sessionsLeft!, s.sessionsTotal!)),
            Text(
              s.due.isZero && s.state != SubscriptionState.cancelled
                  ? l10n.paidFull(l10n.money(s.price))
                  : l10n.paidOf(l10n.money(s.paid), l10n.money(s.price)),
            ),
            if (!s.discount.isZero)
              Text(l10n.discountOf(l10n.money(s.discount))),
            if (s.reason case final reason?) Text(l10n.reasonLine(reason)),
            if (actions.isNotEmpty) Wrap(spacing: 8, children: actions),
          ],
        ),
      ),
    );
  }
}
