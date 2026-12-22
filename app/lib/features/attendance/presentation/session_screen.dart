import 'package:centers_app/core/export/table_export.dart';
import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/core/security/platform_security.dart';
import 'package:centers_app/core/time/center_time.dart';
import 'package:centers_app/core/uuid.dart';
import 'package:centers_app/core/widgets/actions.dart';
import 'package:centers_app/core/widgets/async_result_view.dart';
import 'package:centers_app/core/widgets/form_dialog.dart';
import 'package:centers_app/core/widgets/paged_list.dart';
import 'package:centers_app/features/attendance/domain/attendance_models.dart';
import 'package:centers_app/features/attendance/domain/attendance_repository.dart';
import 'package:centers_app/features/attendance/presentation/attendance_providers.dart';
import 'package:centers_app/features/attendance/presentation/attendance_widgets.dart';
import 'package:centers_app/features/attendance/presentation/offline_bar.dart';
import 'package:centers_app/features/centers/domain/center_models.dart';
import 'package:centers_app/features/centers/presentation/center_providers.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

/// The sheet of one session: everyone who should come and everyone who came.
class SessionScreen extends ConsumerStatefulWidget {
  const new({required this.id, super.key});

  final String id;

  @override
  ConsumerState<SessionScreen> createState() => _SessionScreenState();
}

class _SessionScreenState extends ConsumerState<SessionScreen> {
  /// A record holds the status, so "not recorded" differs from "everyone".
  ({AttendanceStatus? status})? _filter;
  String _text = '';
  bool _busy = false;

  AttendanceRepository get _repo => ref.read(attendanceRepositoryProvider);

  /// Runs one change at a time, reports it and loads the sheet again.
  Future<void> _run<T>(
    Future<Result<T>> Function() action,
    String Function(T value) done, {
    String? conflict,
    String? forbidden,
  }) async {
    if (_busy) return;
    setState(() => _busy = true);
    final result = await action();
    if (!mounted) return;
    setState(() => _busy = false);
    reportResult(
      context,
      result,
      switch (result) {
        Ok(:final value) => done(value),
        Err() => '',
      },
      conflict: conflict,
      forbidden: forbidden,
    );
    ref.invalidate(sheetProvider(widget.id));
  }

  Future<void> _close(SessionSheet s) async {
    final l10n = AppLocalizations.of(context);
    if (s.session.startsAt.isAfter(DateTime.now())) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(l10n.sessionNotStarted)));
      return;
    }
    final sure = await confirmAction(
      context,
      title: l10n.closeSession,
      body: [
        if (s.count(AttendanceStatus.present) == 0) l10n.closeEmptySession,
        l10n.closeSessionBody(s.missing),
      ].join('\n\n'),
      action: l10n.closeSession,
    );
    if (!sure || !mounted) return;
    await _run(() => _repo.close(widget.id), l10n.sessionClosedDone);
  }

  Future<void> _reopen() async {
    final l10n = AppLocalizations.of(context);
    final sure = await confirmAction(
      context,
      title: l10n.reopenSession,
      body: l10n.reopenSessionBody,
      action: l10n.reopenSession,
    );
    if (!sure || !mounted) return;
    await _run(
      () => _repo.reopen(widget.id),
      (_) => l10n.saved,
      forbidden: l10n.reopenForbidden,
    );
  }

  Future<void> _cancel() async {
    final l10n = AppLocalizations.of(context);
    var reason = '';
    final saved = await showFormDialog<void>(
      context,
      title: l10n.cancelSession,
      action: l10n.cancelSession,
      conflict: l10n.sessionHasAttendance,
      fields: (_) => [
        Text(l10n.cancelSessionBody),
        ReasonInput(onChanged: (v) => reason = v),
      ],
      save: () => _repo.cancel(widget.id, reason.trim()),
    );
    if (saved != null) ref.invalidate(sheetProvider(widget.id));
  }

  /// Asks for the reason, then corrects the record.
  Future<void> _correct(
    SheetStudent s,
    AttendanceStatus? status,
    String title,
  ) async {
    var reason = '';
    final saved = await showFormDialog<void>(
      context,
      title: title,
      fields: (_) => [
        Text(s.student.name),
        ReasonInput(onChanged: (v) => reason = v),
      ],
      save: () => _repo.correct(widget.id, s.student.id, status, reason.trim()),
    );
    if (saved != null) ref.invalidate(sheetProvider(widget.id));
  }

  Future<void> _present(SessionSheet sheet, SheetStudent s) async {
    final l10n = AppLocalizations.of(context);
    String? reason;
    if (!sheet.open) {
      // After the session was closed the server wants to know why.
      final written = await showFormDialog<void>(
        context,
        title: l10n.markPresent,
        fields: (_) => [
          Text(s.student.name),
          ReasonInput(onChanged: (v) => reason = v.trim()),
        ],
        save: () async => const Ok(null),
      );
      if (written == null || !mounted) return;
    }
    final eventId = newUuid();
    Future<Result<RecordOutcome>> record(Unpaid unpaid) => _repo.record(
      widget.id,
      ById(s.student.id),
      eventId: eventId,
      unpaid: unpaid,
      reason: reason,
    );
    if (_busy) return;
    setState(() => _busy = true);
    var result = await record(Unpaid.ask);
    if (!mounted) return;
    if (result case Ok(
      value: RecordOutcome(result: RecordResult.mustPay, :final price?),
    )) {
      setState(() => _busy = false);
      final answer = await _askUnpaid(s, price.format(locale: l10n.localeName));
      if (answer == null || !mounted) return;
      setState(() => _busy = true);
      result = await record(answer);
      if (!mounted) return;
    }
    setState(() => _busy = false);
    reportResult(context, result, switch (result) {
      Ok(value: RecordOutcome(:final receipt?)) => l10n.paidReceipt(receipt),
      Ok(value: RecordOutcome(:final cash?)) => l10n.cashWaiting(
        cash.format(locale: l10n.localeName),
      ),
      Ok(value: RecordOutcome(result: RecordResult.recorded, waiting: true)) =>
        l10n.resultWaiting,
      Ok(value: RecordOutcome(result: RecordResult.recorded)) =>
        l10n.resultRecorded,
      Ok(value: RecordOutcome(result: RecordResult.already)) =>
        l10n.resultAlready,
      Ok(value: RecordOutcome(result: RecordResult.noSubscription)) =>
        ref.read(centerIdProvider) == null
            ? l10n.resultSeeOffice
            : '${l10n.resultNoSubscription}. ${l10n.resultNoSubscriptionHint}',
      _ => l10n.resultNotInSubject,
    }, conflict: l10n.sessionNotOpen);
    ref.invalidate(sheetProvider(widget.id));
  }

  Future<Unpaid?> _askUnpaid(SheetStudent s, String amount) {
    final l10n = AppLocalizations.of(context);
    final collect = switch (ref.read(centerAccessProvider).value) {
      Ok(:final value) => value.can(StaffPermission.paymentsCollect),
      _ => false,
    };
    return showDialog<Unpaid>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.resultMustPay(amount)),
        content: Text('${s.student.name}\n${l10n.resultMustPayHint}'),
        actionsOverflowButtonSpacing: 8,
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(l10n.cancel),
          ),
          OutlinedButton(
            onPressed: () => Navigator.pop(context, Unpaid.letIn),
            child: Text(l10n.letIn),
          ),
          if (collect)
            FilledButton(
              onPressed: () => Navigator.pop(context, Unpaid.paidCash),
              child: Text(l10n.collectAmount(amount)),
            ),
        ],
      ),
    );
  }

  Future<void> _collect(SheetStudent s) async {
    final l10n = AppLocalizations.of(context);
    final due = s.unpaid!;
    final amount = due.format(locale: l10n.localeName);
    final sure = await confirmAction(
      context,
      title: l10n.collectAmount(amount),
      body: l10n.collectBody(s.student.name, amount),
      action: l10n.collectAmount(amount),
    );
    if (!sure || !mounted) return;
    final id = newUuid();
    await _run(
      () => _repo.collectCash(s.subscriptionId!, due, requestId: id),
      l10n.paidReceipt,
    );
  }

  Future<void> _actions(SessionSheet sheet, SheetStudent s) async {
    final l10n = AppLocalizations.of(context);
    final change = sheet.canEdit || sheet.open && s.status == null;
    final run = await showModalBottomSheet<Future<void> Function()>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) {
        ListTile item(IconData icon, String text, Future<void> Function() go) =>
            ListTile(
              leading: Icon(icon),
              title: Text(text),
              onTap: () => Navigator.pop(context, go),
            );
        return SafeArea(
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ListTile(
                  title: Text(
                    s.student.name,
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  subtitle: Text(statusText(l10n, s.status)),
                ),
                if (s.status != AttendanceStatus.present &&
                    (sheet.open || sheet.canEdit && sheet.session.canRecord))
                  item(
                    Icons.check_circle_outline,
                    l10n.markPresent,
                    () => _present(sheet, s),
                  ),
                if (s.status != AttendanceStatus.excused && change)
                  item(
                    Icons.event_busy,
                    l10n.markExcused,
                    () =>
                        _correct(s, AttendanceStatus.excused, l10n.markExcused),
                  ),
                if (s.status != AttendanceStatus.absent && sheet.canEdit)
                  item(
                    Icons.cancel_outlined,
                    l10n.markAbsent,
                    () => _correct(s, AttendanceStatus.absent, l10n.markAbsent),
                  ),
                if (s.mine)
                  item(
                    Icons.undo,
                    l10n.undoRecord,
                    () => _run(
                      () => _repo.correct(
                        widget.id,
                        s.student.id,
                        null,
                        l10n.undoReason,
                      ),
                      (_) => l10n.undone,
                      forbidden: l10n.undoTooLate,
                    ),
                  )
                else if (s.status != null && sheet.canEdit)
                  item(
                    Icons.undo,
                    l10n.undoRecord,
                    () => _correct(s, null, l10n.undoRecord),
                  ),
                if (s.unpaid case final due? when s.subscriptionId != null)
                  item(
                    Icons.payments_outlined,
                    l10n.collectAmount(due.format(locale: l10n.localeName)),
                    () => _collect(s),
                  ),
                item(
                  Icons.history,
                  l10n.studentAttendance,
                  () => context.push<void>(
                    AttendanceRoutes.student(s.student.id),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
    if (run != null && mounted) await run();
  }

  ExportTable _table(SessionSheet sheet, List<SheetStudent> rows) {
    final l10n = AppLocalizations.of(context);
    final time = CenterTime();
    return (
      title: sheet.session.title,
      subtitle: [
        time.date(sheet.session.startsAt, l10n.localeName),
        sessionTime(l10n, sheet.session),
        ?sheet.session.teacher,
        l10n.presentCount(sheet.count(AttendanceStatus.present)),
        l10n.absentCount(sheet.count(AttendanceStatus.absent)),
      ].join(' · '),
      headers: [
        l10n.columnNumber,
        l10n.columnName,
        l10n.gradeLabel,
        l10n.columnStatus,
        l10n.columnTime,
      ],
      rows: [
        for (final s in rows)
          [
            '${s.student.number}',
            s.student.name,
            s.student.grade ?? '',
            statusText(l10n, s.status),
            if (s.at case final at?) time.time(at, l10n.localeName) else '',
          ],
      ],
    );
  }

  List<SheetStudent> _visible(SessionSheet sheet) {
    final filter = _filter;
    return [
      for (final s in sheet.students)
        if ((filter == null || s.status == filter.status) &&
            (_text.isEmpty ||
                s.student.name.contains(_text) ||
                '${s.student.number}'.contains(_text)))
          s,
    ];
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final value = ref.watch(sheetProvider(widget.id));
    final sheet = switch (value.value) {
      Ok(:final value) => value,
      _ => null,
    };
    final session = sheet?.session;
    final rows = sheet == null ? const <SheetStudent>[] : _visible(sheet);
    final time = CenterTime();
    return SecureScreen(
      child: Scaffold(
        appBar: AppBar(
          title: Text(session?.title ?? l10n.attendanceSection),
          actions: [
            if (sheet != null && sheet.students.isNotEmpty)
              ExportMenu(table: () => _table(sheet, rows)),
            if (session != null &&
                session.canRecord &&
                session.status != SessionStatus.cancelled)
              PopupMenuButton<VoidCallback>(
                onSelected: (run) => run(),
                itemBuilder: (_) => [
                  if (session.status == SessionStatus.closed)
                    PopupMenuItem(
                      value: _reopen,
                      child: Text(l10n.reopenSession),
                    )
                  else
                    PopupMenuItem(
                      value: _cancel,
                      child: Text(l10n.cancelSession),
                    ),
                ],
              ),
          ],
        ),
        // Not in the body, so that messages show above the buttons.
        bottomNavigationBar: sheet == null || !sheet.open
            ? null
            : SafeArea(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Row(
                    spacing: 12,
                    children: [
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: _busy
                              ? null
                              : () async {
                                  await context.push(
                                    AttendanceRoutes.scan(widget.id),
                                  );
                                  ref.invalidate(sheetProvider(widget.id));
                                },
                          icon: const Icon(Icons.qr_code_scanner),
                          label: Text(l10n.scanAttendance),
                        ),
                      ),
                      Expanded(
                        child: OutlinedButton(
                          onPressed: _busy ? null : () => _close(sheet),
                          child: Text(l10n.closeSession),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
        body: SafeArea(
          child: sheet == null || session == null
              ? Center(
                  child: AsyncResultView(
                    value: value,
                    onRetry: () => ref.invalidate(sheetProvider(widget.id)),
                    builder: (_, _) => const SizedBox.shrink(),
                  ),
                )
              : Column(
                  children: [
                    const OfflineBar(),
                    if (_busy) const LinearProgressIndicator(),
                    Expanded(
                      child: RefreshIndicator(
                        onRefresh: () async =>
                            ref.invalidate(sheetProvider(widget.id)),
                        child: ListView.builder(
                          physics: const AlwaysScrollableScrollPhysics(),
                          itemCount: rows.length + 2,
                          itemBuilder: (context, i) {
                            if (i == 0) return _head(l10n, sheet);
                            if (i == rows.length + 1) {
                              return rows.isEmpty
                                  ? EmptyView(
                                      message: sheet.students.isEmpty
                                          ? l10n.noStudentsInSession
                                          : l10n.noMatches,
                                    )
                                  : const SizedBox(height: 16);
                            }
                            final s = rows[i - 1];
                            return ListTile(
                              leading: StatusIcon(s.status),
                              title: Text(s.student.name),
                              subtitle: Text(
                                [
                                  '${s.student.number}',
                                  statusText(l10n, s.status),
                                  if (s.at case final at?)
                                    time.time(at, l10n.localeName),
                                  if (s.waiting) l10n.waitingToSend,
                                  if (s.otherGroup) l10n.otherGroupMark,
                                  if (s.unpaid case final due?)
                                    l10n.owes(
                                      due.format(locale: l10n.localeName),
                                    ),
                                ].join(' · '),
                              ),
                              onTap: _busy ? null : () => _actions(sheet, s),
                            );
                          },
                        ),
                      ),
                    ),
                  ],
                ),
        ),
      ),
    );
  }

  Widget _head(AppLocalizations l10n, SessionSheet sheet) {
    final s = sheet.session;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListTile(
          title: Text(CenterTime().date(s.startsAt, l10n.localeName)),
          subtitle: Text(
            [
              sessionTime(l10n, s),
              ?s.teacher,
              if (s.status == SessionStatus.closed) l10n.sessionClosedMark,
              if (s.status == SessionStatus.cancelled)
                l10n.sessionCancelledMark,
            ].join(' · '),
          ),
        ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            spacing: 8,
            children: [
              ChoiceChip(
                label: Text('${l10n.everyone} ${sheet.students.length}'),
                selected: _filter == null,
                onSelected: (_) => setState(() => _filter = null),
              ),
              for (final status in [...AttendanceStatus.values, null])
                if (sheet.count(status) > 0 || _filter == (status: status))
                  ChoiceChip(
                    label: Text(
                      '${statusText(l10n, status)} ${sheet.count(status)}',
                    ),
                    selected: _filter == (status: status),
                    onSelected: (_) =>
                        setState(() => _filter = (status: status)),
                  ),
            ],
          ),
        ),
        SearchField(
          label: l10n.searchNameOrNumber,
          onChanged: (text) => setState(() => _text = text),
        ),
      ],
    );
  }
}
