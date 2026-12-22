import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/core/security/platform_security.dart';
import 'package:centers_app/core/time/center_time.dart';
import 'package:centers_app/core/widgets/paged_list.dart';
import 'package:centers_app/features/catalog/presentation/catalog_providers.dart';
import 'package:centers_app/features/centers/domain/center_models.dart';
import 'package:centers_app/features/centers/presentation/center_providers.dart';
import 'package:centers_app/features/payments/domain/payment_models.dart';
import 'package:centers_app/features/payments/domain/payment_repository.dart';
import 'package:centers_app/features/payments/presentation/collect_dialog.dart';
import 'package:centers_app/features/payments/presentation/payment_providers.dart';
import 'package:centers_app/features/students/presentation/students_screen.dart';
import 'package:centers_app/features/teachers/presentation/teacher_providers.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

/// Receipts of the center, of one student, or a student's own; found by number
/// or by day.
class ReceiptsScreen extends ConsumerStatefulWidget {
  const new({this.studentId, super.key});

  final String? studentId;

  @override
  ConsumerState<ReceiptsScreen> createState() => _ReceiptsScreenState();
}

class _ReceiptsScreenState extends ConsumerState<ReceiptsScreen> {
  var _list = GlobalKey<PagedListState<ReceiptRow>>();
  String _number = '';
  String? _date;

  void _filter(VoidCallback change) => setState(() {
    change();
    _list = GlobalKey();
  });

  Future<void> _pickDay() async {
    final today = DateTime.parse(centerToday());
    final picked = await showDatePicker(
      context: context,
      initialDate: DateTime.parse(_date ?? centerToday()),
      firstDate: DateTime(today.year - 5),
      lastDate: today,
    );
    if (picked == null || !mounted) return;
    _filter(
      () => _date = DateTime.utc(
        picked.year,
        picked.month,
        picked.day,
      ).toIso8601String().substring(0, 10),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final date = _date;
    ref.listen(moneyVersionProvider, (_, _) => _list.currentState?.refresh());
    return SecureScreen(
      child: Scaffold(
        appBar: AppBar(title: Text(l10n.receiptsTitle)),
        body: SafeArea(
          child: Column(
            children: [
              SearchField(
                label: l10n.receiptSearch,
                onChanged: (text) => _filter(() => _number = text),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: InputChip(
                    avatar: const Icon(Icons.calendar_month),
                    label: Text(date == null ? l10n.anyDay : l10n.day(date)),
                    onPressed: _pickDay,
                    onDeleted: date == null
                        ? null
                        : () => _filter(() => _date = null),
                    deleteButtonTooltipMessage: l10n.anyDay,
                  ),
                ),
              ),
              Expanded(
                child: PagedList<ReceiptRow>(
                  key: _list,
                  pageSize: PaymentRepository.pageSize,
                  emptyMessage: l10n.noReceipts,
                  load: (after) => ref
                      .read(paymentRepositoryProvider)
                      .receiptList(
                        studentId: widget.studentId,
                        number: _number.isEmpty ? null : _number,
                        date: _date,
                        after: after,
                      ),
                  itemBuilder: (context, r) => _ReceiptTile(r),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ReceiptTile extends StatelessWidget {
  const new(this.r);

  final ReceiptRow r;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = Theme.of(context).colorScheme;
    final back = r.kind != PaymentKind.payment;
    return ListTile(
      leading: Icon(
        back ? Icons.undo : Icons.receipt_long,
        color: back ? colors.error : null,
      ),
      title: Text('${r.student} · ${l10n.money(r.amount)}'),
      subtitle: Text(
        [
          if (r.kind == PaymentKind.voided) l10n.receiptVoid,
          if (r.kind == PaymentKind.refund) l10n.receiptRefund,
          '${l10n.receiptNumber(r.number)} · ${l10n.method(r.method)}',
          r.title,
          CenterTime().date(r.at, l10n.localeName),
        ].join('\n'),
      ),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => context.push(PaymentRoutes.receipt([r.id])),
    );
  }
}

/// A list of students to act on, filtered by subject.
class _SubjectList<T> extends ConsumerStatefulWidget {
  const new({
    required this.title,
    required this.empty,
    required this.load,
    required this.itemBuilder,
  });

  final String title;
  final String empty;
  final PageLoader<T> load;
  final Widget Function(BuildContext context, T item) itemBuilder;

  @override
  ConsumerState<_SubjectList<T>> createState() => _SubjectListState<T>();
}

typedef PageLoader<T> = Future<Result<List<T>>> Function(
  String? subjectId,
  T? after,
);

class _SubjectListState<T> extends ConsumerState<_SubjectList<T>> {
  var _list = GlobalKey<PagedListState<T>>();
  String? _subject;

  @override
  Widget build(BuildContext context) {
    final subjects = loadedOrEmpty(ref.watch(subjectsProvider));
    ref.listen(moneyVersionProvider, (_, _) => _list.currentState?.refresh());
    return SecureScreen(
      child: Scaffold(
        appBar: AppBar(title: Text(widget.title)),
        body: SafeArea(
          child: Column(
            children: [
              if (subjects.isNotEmpty)
                SubjectChips(
                  subjects: [for (final s in subjects) (s.id, s.title)],
                  selected: _subject,
                  onChanged: (id) => setState(() {
                    _subject = id;
                    _list = GlobalKey();
                  }),
                ),
              Expanded(
                child: PagedList<T>(
                  key: _list,
                  pageSize: PaymentRepository.pageSize,
                  emptyMessage: widget.empty,
                  load: (after) => widget.load(_subject, after),
                  itemBuilder: widget.itemBuilder,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Who owes money, the largest first, with one tap to collect.
class DuesScreen extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final collect = canDo(ref, StaffPermission.paymentsCollect);
    return _SubjectList<DueRow>(
      title: l10n.duesTitle,
      empty: l10n.noDues,
      load: (subject, after) => ref
          .read(paymentRepositoryProvider)
          .dues(subjectId: subject, after: after),
      itemBuilder: (context, d) => _PersonTile(
        name: '${d.name} · ${d.number}',
        lines: [
          l10n.owes(l10n.money(d.due)),
          l10n.dueItems(d.items, l10n.day(d.since)),
        ],
        studentId: d.studentId,
        action: collect ? l10n.collectPart : null,
        onAction: () => collectMoney(
          context,
          ref,
          studentId: d.studentId,
          name: d.name,
          due: d.due,
        ),
      ),
    );
  }
}

/// Subscriptions that end soon or ended, the most urgent first.
class RenewalsScreen extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final collect = canDo(ref, StaffPermission.paymentsCollect);
    return _SubjectList<RenewalRow>(
      title: l10n.renewalsTitle,
      empty: l10n.noRenewals,
      load: (subject, after) => ref
          .read(paymentRepositoryProvider)
          .renewals(subjectId: subject, after: after),
      itemBuilder: (context, r) => _PersonTile(
        name: '${r.name} · ${r.number}',
        lines: [
          r.title,
          [
            if (r.sessionsLeft == 0)
              l10n.stateUsedUp
            else if (r.ended)
              l10n.endedOn(l10n.day(r.endsOn))
            else
              l10n.endsOnLine(l10n.day(r.endsOn)),
            if (r.sessionsLeft case final left? when left > 0 && !r.ended)
              l10n.sessionsLeft(left),
          ].join(' · '),
        ],
        studentId: r.studentId,
        action: collect ? l10n.renewAction : null,
        onAction: () =>
            context.push(PaymentRoutes.sell(r.studentId, renew: r.id)),
      ),
    );
  }
}

class _PersonTile extends StatelessWidget {
  const new({
    required this.name,
    required this.lines,
    required this.studentId,
    required this.action,
    required this.onAction,
  });

  final String name;
  final List<String> lines;
  final String studentId;
  final String? action;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) => ListTile(
    title: Text(name),
    subtitle: Text(lines.join('\n')),
    onTap: () => context.push(PaymentRoutes.account(studentId)),
    trailing: switch (action) {
      final label? => FilledButton.tonal(
        onPressed: onAction,
        child: Text(label),
      ),
      null => const Icon(Icons.chevron_right),
    },
  );
}
