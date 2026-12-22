import 'dart:async';

import 'package:centers_app/core/export/table_export.dart';
import 'package:centers_app/core/money/money.dart';
import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/core/security/platform_security.dart';
import 'package:centers_app/core/uuid.dart';
import 'package:centers_app/core/widgets/actions.dart';
import 'package:centers_app/core/widgets/async_result_view.dart';
import 'package:centers_app/core/widgets/data_page.dart';
import 'package:centers_app/core/widgets/form_dialog.dart';
import 'package:centers_app/core/widgets/paged_list.dart';
import 'package:centers_app/features/accounting/domain/accounting_models.dart';
import 'package:centers_app/features/accounting/domain/accounting_repository.dart';
import 'package:centers_app/features/accounting/presentation/accounting_providers.dart';
import 'package:centers_app/features/accounting/presentation/accounts_screens.dart';
import 'package:centers_app/features/attendance/domain/attendance_models.dart';
import 'package:centers_app/features/attendance/presentation/attendance_widgets.dart';
import 'package:centers_app/features/auth/domain/auth_status.dart';
import 'package:centers_app/features/auth/presentation/auth_providers.dart';
import 'package:centers_app/features/centers/domain/center_models.dart';
import 'package:centers_app/features/centers/presentation/center_providers.dart';
import 'package:centers_app/features/payments/domain/payment_models.dart';
import 'package:centers_app/features/payments/presentation/collect_dialog.dart';
import 'package:centers_app/features/payments/presentation/payment_providers.dart';
import 'package:centers_app/features/teachers/presentation/teacher_providers.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

/// "احسبلي": the figures of one teacher for a month or any period. The center
/// opens it with a [teacherId], a teacher with the [centerId] of his center.
class TeacherReportScreen extends ConsumerStatefulWidget {
  const new({this.teacherId, this.centerId, super.key});

  final String? teacherId;
  final String? centerId;

  @override
  ConsumerState<TeacherReportScreen> createState() => _TeacherReportState();
}

class _TeacherReportState extends ConsumerState<TeacherReportScreen> {
  Month _month = Month.of(centerToday());
  DateTimeRange? _range;

  bool get _self => widget.teacherId == null;

  static String _day(DateTime d) => DateFormat('yyyy-MM-dd', 'en').format(d);

  Future<void> _pickRange() async {
    final today = DateTime.parse(centerToday());
    final range = await showDateRangePicker(
      context: context,
      firstDate: DateTime(today.year - 5),
      lastDate: today,
      initialDateRange: _range,
    );
    if (range != null && mounted) setState(() => _range = range);
  }

  /// Name and value of every figure, for the screen and the file.
  List<(String, String)> _money(AppLocalizations l10n, Figures f) => [
    if (f.full case final full?) ...[
      (l10n.collectedLabel, l10n.money(full.collected)),
      (l10n.teacherDuesLabel, l10n.money(f.teacher)),
      (l10n.centerDuesLabel, l10n.money(full.center)),
      if (!full.pending.isZero)
        (l10n.pendingShareLabel, l10n.money(full.pending)),
      (l10n.unpaidLabel, l10n.money(full.unpaid)),
    ] else
      (l10n.myShareLabel, l10n.money(f.teacher)),
  ];

  List<(String, String)> _students(AppLocalizations l10n, Figures f) => [
    (l10n.packageStudentsLabel, '${f.packageStudents}'),
    (l10n.subscriptionStudentsLabel, '${f.subscriptionStudents}'),
    (l10n.perSessionStudentsLabel, '${f.perSessionStudents}'),
    (l10n.presentTimesLabel, '${f.present}'),
  ];

  String _period(AppLocalizations l10n, CalcReport r) =>
      l10n.periodLine(l10n.day(r.from), l10n.day(r.to));

  ExportTable _table(CalcReport r) {
    final l10n = AppLocalizations.of(context);
    final balance = r.balance;
    return (
      title: l10n.calcFor(r.teacher),
      subtitle: '${r.center} · ${_period(l10n, r)}',
      headers: [l10n.subjectTitle, l10n.columnItem, l10n.columnValue],
      rows: [
        for (final (label, value) in [
          ..._money(l10n, r.total),
          (
            _self ? l10n.receivedLabel : l10n.paidToHimLabel,
            l10n.money(r.paidOut),
          ),
          (
            balance.isNegative
                ? (_self ? l10n.myOverpaidLabel : l10n.overpaidLabel)
                : (_self ? l10n.myBalanceLabel : l10n.balanceLabel),
            l10n.money(balance.isNegative ? -balance : balance),
          ),
          ..._students(l10n, r.total),
        ])
          [l10n.allSubjectsTotal, label, value],
        for (final s in r.subjects)
          for (final (label, value) in [
            ..._money(l10n, s.figures),
            ..._students(l10n, s.figures),
          ])
            [s.title, label, value],
      ],
    );
  }

  Future<void> _pay(CalcReport r, String teacherId) async {
    final l10n = AppLocalizations.of(context);
    // One id for the whole dialog: pressing again after a lost answer is safe.
    final request = newUuid();
    var amount = r.balance.inputText;
    var method = PaymentMethod.cash;
    var note = '';
    final paid = await showFormDialog<void>(
      context,
      title: l10n.payTeacher,
      action: l10n.payTeacher,
      conflict: l10n.payTeacherConflict,
      fields: (update) => [
        Text(l10n.payTeacherBody(r.teacher, l10n.money(r.balance))),
        FormInput(
          label: l10n.amountLabel,
          initial: amount,
          numeric: true,
          validator: amountRule(l10n, r.balance),
          onChanged: (v) => amount = v,
        ),
        MethodInput(value: method, onChanged: (m) => update(() => method = m)),
        FormInput(
          label: l10n.payNoteLabel,
          helper: l10n.payNoteHint,
          validator: (v) =>
              (v ?? '').trim().length > 200 ? l10n.payNoteTooLong : null,
          onChanged: (v) => note = v,
        ),
      ],
      save: () => ref
          .read(accountingRepositoryProvider)
          .pay(
            teacherId,
            Money.tryParse(amount)!,
            method,
            requestId: request,
            note: note.trim().isEmpty ? null : note.trim(),
          ),
    );
    if (!mounted) return;
    // After a refusal too: the balance on screen may be old.
    moneyChanged(ref);
    if (paid == null) return;
    reportResult(
      context,
      paid,
      l10n.paidTeacher(l10n.money(Money.tryParse(amount)!)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final centerId = widget.centerId ?? ref.watch(centerIdProvider);
    final teacherId =
        widget.teacherId ??
        ref.watch(
          authStatusProvider.select((s) => s is SignedIn ? s.userId : null),
        );
    if (centerId == null || teacherId == null) {
      return Scaffold(appBar: AppBar(), body: const EmptyView());
    }
    final range = _range;
    final provider = reportProvider((
      centerId: centerId,
      teacherId: teacherId,
      from: range == null ? _month.first : _day(range.start),
      to: range == null ? _month.last : _day(range.end),
    ));
    final value = ref.watch(provider);
    final report = switch (value.value) {
      Ok(:final value) => value,
      _ => null,
    };
    final mayPay =
        !_self &&
        canDo(ref, StaffPermission.cashboxManage) &&
        canDo(ref, StaffPermission.accountingView);
    List<Widget> tiles(List<(String, String)> rows) => [
      for (final (label, value) in rows) InfoTile(label, value),
    ];
    return SecureScreen(
      child: DataPage<CalcReport>(
        title: _self
            ? report?.center ?? l10n.calcTitle
            : report == null
            ? l10n.calcTitle
            : l10n.calcFor(report.teacher),
        value: value,
        onRefresh: () => ref.invalidate(provider),
        actions: [
          IconButton(
            tooltip: l10n.pickPeriod,
            icon: const Icon(Icons.date_range),
            onPressed: _pickRange,
          ),
          if (report != null) ExportMenu(table: () => _table(report)),
        ],
        header: range == null
            ? MonthBar(
                month: _month,
                onChanged: (m) => setState(() => _month = m),
              )
            : ListTile(
                title: Text(
                  l10n.periodLine(
                    l10n.day(_day(range.start)),
                    l10n.day(_day(range.end)),
                  ),
                  textAlign: TextAlign.center,
                ),
                trailing: IconButton(
                  tooltip: l10n.backToMonth,
                  icon: const Icon(Icons.close),
                  onPressed: () => setState(() => _range = null),
                ),
              ),
        builder: (context, r) => [
          if (r.closed) const ClosedNote(),
          if (r.waiting)
            ListTile(
              leading: const Icon(Icons.hourglass_empty),
              title: Text(l10n.shareWaitingNote),
            ),
          BalanceTile(r.balance, self: _self),
          if (mayPay && r.balance.piasters > 0)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: FilledButton.icon(
                onPressed: () => _pay(r, teacherId),
                icon: const Icon(Icons.payments),
                label: Text(l10n.payTeacher),
              ),
            ),
          ListTile(
            leading: const Icon(Icons.history),
            title: Text(_self ? l10n.myPayoutsTitle : l10n.payoutsTitle),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute<void>(
                builder: (_) => PayoutsScreen(
                  centerId: centerId,
                  teacherId: teacherId,
                  teacher: r.teacher,
                  self: _self,
                ),
              ),
            ),
          ),
          SectionTitle(l10n.moneySection),
          ...tiles(_money(l10n, r.total)),
          InfoTile(
            _self ? l10n.receivedLabel : l10n.paidToHimLabel,
            l10n.money(r.paidOut),
          ),
          SectionTitle(l10n.studentsSection),
          ...tiles(_students(l10n, r.total)),
          if (r.subjects.isNotEmpty) SectionTitle(l10n.perSubjectSection),
          for (final s in r.subjects)
            ExpansionTile(
              title: Text(s.title),
              subtitle: Text(l10n.money(s.figures.teacher)),
              children: tiles([
                ..._money(l10n, s.figures),
                ..._students(l10n, s.figures),
              ]),
            ),
        ],
      ),
    );
  }
}

/// Everything the center paid this teacher, newest first.
class PayoutsScreen extends ConsumerStatefulWidget {
  const new({
    required this.centerId,
    required this.teacherId,
    required this.teacher,
    required this.self,
    super.key,
  });

  final String centerId;
  final String teacherId;
  final String teacher;
  final bool self;

  @override
  ConsumerState<PayoutsScreen> createState() => _PayoutsState();
}

class _PayoutsState extends ConsumerState<PayoutsScreen> {
  final _list = GlobalKey<PagedListState<Payout>>();

  Future<void> _undo(Payout p) async {
    final l10n = AppLocalizations.of(context);
    var reason = '';
    final done = await showFormDialog<void>(
      context,
      title: l10n.undoPayout,
      action: l10n.undoPayout,
      conflict: l10n.undoPayoutConflict,
      fields: (_) => [
        Text(l10n.undoPayoutBody(l10n.money(p.amount), widget.teacher)),
        ReasonInput(onChanged: (v) => reason = v),
      ],
      save: () => ref
          .read(accountingRepositoryProvider)
          .undoPayout(p.id, reason.trim()),
    );
    if (done == null || !mounted) return;
    reportResult(context, done, l10n.payoutUndoneDone);
    moneyChanged(ref);
    unawaited(_list.currentState?.refresh());
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final mayUndo = !widget.self && isOwner(ref);
    return SecureScreen(
      child: Scaffold(
        appBar: AppBar(
          title: Text(widget.self ? l10n.myPayoutsTitle : l10n.payoutsTitle),
        ),
        body: SafeArea(
          child: PagedList<Payout>(
            key: _list,
            pageSize: AccountingRepository.pageSize,
            emptyMessage: l10n.noPayouts,
            load: (after) => ref
                .read(accountingRepositoryProvider)
                .payouts(widget.centerId, widget.teacherId, after: after),
            itemBuilder: (context, p) {
              final undone = p.undoneReason;
              return ListTile(
                title: Text(
                  l10n.money(p.amount),
                  style: undone == null
                      ? null
                      : const TextStyle(decoration: TextDecoration.lineThrough),
                ),
                subtitle: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('${l10n.day(p.paidOn)} · ${l10n.method(p.method)}'),
                    if (p.paidBy case final by?) Text(l10n.payoutBy(by)),
                    if (p.note case final note?) Text(note),
                    if (undone != null) Text(l10n.payoutUndone(undone)),
                  ],
                ),
                trailing: mayUndo && undone == null
                    ? IconButton(
                        tooltip: l10n.undoPayout,
                        icon: const Icon(Icons.undo),
                        onPressed: () => _undo(p),
                      )
                    : null,
              );
            },
          ),
        ),
      ),
    );
  }
}
