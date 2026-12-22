import 'dart:async';

import 'package:centers_app/core/error/failure.dart';
import 'package:centers_app/core/error/failure_message.dart';
import 'package:centers_app/core/money/money.dart';
import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/core/security/platform_security.dart';
import 'package:centers_app/core/uuid.dart';
import 'package:centers_app/core/widgets/actions.dart';
import 'package:centers_app/core/widgets/async_result_view.dart';
import 'package:centers_app/core/widgets/form_dialog.dart';
import 'package:centers_app/features/catalog/presentation/catalog_providers.dart';
import 'package:centers_app/features/centers/presentation/center_providers.dart';
import 'package:centers_app/features/payments/domain/payment_models.dart';
import 'package:centers_app/features/payments/domain/sale.dart';
import 'package:centers_app/features/payments/presentation/collect_dialog.dart';
import 'package:centers_app/features/payments/presentation/payment_providers.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

/// Choose a package or a subject subscription, then confirm its start and the
/// money. Closes with true when it was sold.
class SellScreen extends ConsumerStatefulWidget {
  const new({required this.studentId, this.renew, this.subject, super.key});

  final String studentId;

  /// A subscription to repeat.
  final String? renew;

  /// The subject he needs now.
  final String? subject;

  @override
  ConsumerState<SellScreen> createState() => _SellScreenState();
}

class _SellScreenState extends ConsumerState<SellScreen> {
  SaleItem? _item;
  bool _all = false;

  /// Once only: after that the user chooses.
  bool _guessed = false;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final account = ref.watch(accountProvider(widget.studentId));
    final subjects = ref.watch(subjectsProvider);
    final packages = ref.watch(packagesProvider);
    return SecureScreen(
      child: PopScope(
        canPop: _item == null,
        onPopInvokedWithResult: (popped, _) {
          if (!popped) setState(() => _item = null);
        },
        child: Scaffold(
          appBar: AppBar(title: Text(l10n.newSubscription)),
          body: SafeArea(
            child: AsyncResultView(
              value: account,
              onRetry: () => ref.invalidate(accountProvider(widget.studentId)),
              builder: (context, a) => AsyncResultView(
                value: subjects,
                onRetry: () => ref.invalidate(subjectsProvider),
                builder: (context, subjects) => AsyncResultView(
                  value: packages,
                  onRetry: () => ref.invalidate(packagesProvider),
                  builder: (context, packages) =>
                      _body(l10n, a, saleItems(subjects, packages)),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _body(AppLocalizations l10n, StudentAccount a, List<SaleItem> items) {
    if (!_guessed) {
      _guessed = true;
      final old = a.subscriptions
          .where((s) => s.id == widget.renew)
          .firstOrNull;
      if (old != null) _item = items.where((i) => i.renews(old)).firstOrNull;
    }
    final item = _item;
    if (item != null) {
      return _SaleForm(
        key: ObjectKey(item),
        account: a,
        item: item,
        onChange: () => setState(() => _item = null),
      );
    }
    final wanted = switch (widget.subject) {
      final id? => {id},
      null => a.enrolled,
    };
    final his = [
      for (final i in items)
        if (i.subjectIds.any(wanted.contains)) i,
    ];
    final all = _all || wanted.isEmpty;
    final shown = all ? items : his;
    return ListView.builder(
      itemCount: shown.length + 2,
      itemBuilder: (context, i) {
        if (i == 0) {
          return ListTile(
            title: Text('${a.name} · ${a.number}'),
            subtitle: Text(l10n.chooseSubscription),
          );
        }
        if (i == shown.length + 1) {
          return Column(
            children: [
              if (shown.isEmpty) EmptyView(message: l10n.noSaleItems),
              if (wanted.isNotEmpty)
                TextButton(
                  onPressed: () => setState(() => _all = !all),
                  child: Text(all ? l10n.hisSubjectsOnly : l10n.allSubjects),
                ),
            ],
          );
        }
        final item = shown[i - 1];
        return Card(
          margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
          child: ListTile(
            leading: Icon(
              item.kind == SubscriptionKind.package
                  ? Icons.inventory_2
                  : Icons.menu_book,
            ),
            title: Text(item.title),
            subtitle: Text('${l10n.money(item.price)}\n${_terms(l10n, item)}'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => setState(() => _item = item),
          ),
        );
      },
    );
  }
}

String _terms(AppLocalizations l10n, SaleItem i) => switch (i.kind) {
  SubscriptionKind.monthly => l10n.priceMonthly,
  SubscriptionKind.sessionBundle => l10n.priceBundle(
    i.sessions ?? 0,
    i.days ?? 0,
  ),
  _ => l10n.validFor(i.days ?? 0),
};

class _SaleForm extends ConsumerStatefulWidget {
  const new({
    required this.account,
    required this.item,
    required this.onChange,
    super.key,
  });

  final StudentAccount account;
  final SaleItem item;
  final VoidCallback onChange;

  @override
  ConsumerState<_SaleForm> createState() => _SaleFormState();
}

class _SaleFormState extends ConsumerState<_SaleForm> {
  final _form = GlobalKey<FormState>();
  final String _request = newUuid();
  late final List<SaleStart> _starts = saleStarts(widget.item, widget.account);
  late String? _start = _starts.firstOrNull?.date;

  /// A day the user picked, not one of [_starts].
  String? _otherDay;
  bool _discounting = false;
  String _discount = '';
  String _reason = '';

  /// Null until the user types: the whole price.
  String? _paid;
  PaymentMethod _method = PaymentMethod.cash;
  bool _busy = false;
  Failure? _failure;

  Money get _price {
    final discount = _discounting ? Money.tryParse(_discount) : null;
    final left = widget.item.price - (discount ?? Money.zero);
    return left.isNegative ? widget.item.price : left;
  }

  Future<void> _pickDay() async {
    final today = DateTime.parse(widget.account.today);
    final picked = await showDatePicker(
      context: context,
      initialDate: today,
      firstDate: today,
      lastDate: DateTime(today.year, today.month, today.day + 60),
    );
    if (picked == null || !mounted) return;
    final date = DateTime.utc(
      picked.year,
      picked.month,
      picked.day,
    ).toIso8601String().substring(0, 10);
    setState(() {
      _otherDay = _starts.any((s) => s.date == date) ? null : date;
      _start = date;
    });
  }

  Future<void> _sell() async {
    final start = _start;
    if (_busy || start == null || !_form.currentState!.validate()) return;
    final l10n = AppLocalizations.of(context);
    final (item, a) = (widget.item, widget.account);
    final discount = _discounting ? Money.tryParse(_discount)! : Money.zero;
    final paid = Money.tryParse(_paid ?? _price.inputText)!;
    final left = _price - paid;
    final covered = _coveredText(l10n, start);
    final sure = await confirmAction(
      context,
      title: l10n.newSubscription,
      body: [
        l10n.sellBody(
          a.name,
          item.title,
          l10n.periodRange(l10n.day(start), l10n.day(item.endsOn(start))),
        ),
        if (!discount.isZero) l10n.discountOf(l10n.money(discount)),
        if (!paid.isZero)
          l10n.sellPaidBody(l10n.money(paid), l10n.method(_method)),
        if (!left.isZero) l10n.sellLeftBody(l10n.money(left)),
        ?covered,
      ].join('\n\n'),
      action: l10n.sellAction,
    );
    if (!sure || !mounted) return;
    setState(() {
      _busy = true;
      _failure = null;
    });
    final result = await ref
        .read(paymentRepositoryProvider)
        .sell(
          a.studentId,
          item,
          startsOn: start,
          requestId: _request,
          discount: discount,
          discountReason: discount.isZero ? null : _reason.trim(),
          paid: paid,
          method: _method,
        );
    if (!mounted) return;
    switch (result) {
      case Ok(value: final receipt):
        if (receipt == null) {
          reportResult(context, result, l10n.sold);
        } else {
          showPaid(context, l10n.sold, Ok([receipt]));
        }
        moneyChanged(ref);
        // Past the page's own back step, which only undoes the choice.
        Navigator.of(context).pop(true);
      case Err(:final failure):
        setState(() {
          _busy = false;
          _failure = failure;
        });
    }
  }

  String? _coveredText(AppLocalizations l10n, String start) {
    final covered = coveredSessions(widget.item, start, widget.account);
    return covered.isEmpty
        ? null
        : l10n.coversSessions(
            covered.length,
            l10n.money(covered.fold(Money.zero, (sum, s) => sum + s.due)),
          );
  }

  String _startText(AppLocalizations l10n, SaleStart s) => switch (s.reason) {
    StartReason.today => l10n.startToday,
    StartReason.unpaidSession => l10n.startUnpaid(l10n.day(s.date)),
    StartReason.afterCurrent => l10n.startAfter(l10n.day(s.date)),
    StartReason.thisMonth => l10n.startThisMonth(_month(l10n, s.date)),
    StartReason.nextMonth => l10n.startNextMonth(_month(l10n, s.date)),
  };

  static String _month(AppLocalizations l10n, String date) =>
      DateFormat.yMMMM(l10n.localeName).format(DateTime.parse(date));

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final (item, start, price) = (widget.item, _start, _price);
    final failure = _failure;
    final covered = start == null ? null : _coveredText(l10n, start);
    return Form(
      key: _form,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            '${widget.account.name} · ${widget.account.number}',
            style: theme.textTheme.titleMedium,
          ),
          Card(
            child: ListTile(
              title: Text(item.title),
              subtitle: Text(
                '${_terms(l10n, item)}\n${l10n.money(item.price)}',
              ),
              trailing: TextButton(
                onPressed: _busy ? null : widget.onChange,
                child: Text(l10n.changeAction),
              ),
            ),
          ),
          if (start == null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Text(l10n.bothMonthsSold),
            )
          else ...[
            const SizedBox(height: 16),
            Text(l10n.startLabel, style: theme.textTheme.titleMedium),
            RadioGroup<String>(
              groupValue: start,
              onChanged: (v) => setState(() => _start = v),
              child: Column(
                children: [
                  for (final s in _starts)
                    RadioListTile(
                      contentPadding: EdgeInsets.zero,
                      value: s.date,
                      title: Text(_startText(l10n, s)),
                    ),
                  if (_otherDay case final day?)
                    RadioListTile(
                      contentPadding: EdgeInsets.zero,
                      value: day,
                      title: Text(l10n.startOtherDate(l10n.day(day))),
                    ),
                ],
              ),
            ),
            if (item.days != null)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton.icon(
                  onPressed: _pickDay,
                  icon: const Icon(Icons.calendar_month),
                  label: Text(l10n.startOther),
                ),
              ),
            Text(l10n.endsOnLine(l10n.day(item.endsOn(start)))),
            if (covered != null)
              Card(
                margin: const EdgeInsets.only(top: 12),
                child: ListTile(
                  leading: const Icon(Icons.info_outline),
                  title: Text(covered),
                ),
              ),
            const Divider(height: 32),
            if (isOwner(ref)) ...[
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(l10n.giveDiscount),
                value: _discounting,
                onChanged: (on) => setState(() => _discounting = on),
              ),
              if (_discounting) ...[
                FormInput(
                  label: l10n.discountAmount,
                  initial: _discount,
                  numeric: true,
                  validator: (v) {
                    final amount = Money.tryParse(v ?? '');
                    if (amount == null) return l10n.priceRule;
                    if (amount.isZero) return l10n.amountRule;
                    return amount.piasters > item.price.piasters
                        ? l10n.discountTooBig
                        : null;
                  },
                  onChanged: (v) => setState(() => _discount = v),
                ),
                const SizedBox(height: 12),
                FormInput(
                  label: l10n.discountReason,
                  initial: _reason,
                  validator: (v) =>
                      (v ?? '').trim().length < 3 ? l10n.reasonRule : null,
                  onChanged: (v) => _reason = v,
                ),
                const SizedBox(height: 12),
                Text(
                  l10n.priceAfterDiscount(l10n.money(price)),
                  style: theme.textTheme.titleMedium,
                ),
              ],
              const SizedBox(height: 12),
            ],
            FormInput(
              // Follows the price until the user writes an amount.
              key: ValueKey(_paid == null ? price : null),
              label: l10n.paidNow,
              helper: l10n.paidNowHint,
              initial: _paid ?? price.inputText,
              numeric: true,
              validator: amountRule(l10n, price, zero: true),
              onChanged: (v) => _paid = v,
            ),
            const SizedBox(height: 12),
            MethodInput(
              value: _method,
              onChanged: (m) => setState(() => _method = m),
            ),
            const SizedBox(height: 16),
            if (failure != null)
              Semantics(
                liveRegion: true,
                child: Text(
                  failure is ConflictFailure
                      ? l10n.sellConflict
                      : failureMessage(l10n, failure),
                  style: TextStyle(color: theme.colorScheme.error),
                ),
              ),
            if (_busy) const LinearProgressIndicator(),
            const SizedBox(height: 8),
            FilledButton(
              onPressed: _busy ? null : _sell,
              child: Text(l10n.sellAction),
            ),
          ],
        ],
      ),
    );
  }
}
