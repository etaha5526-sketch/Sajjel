import 'package:centers_app/core/error/failure.dart';
import 'package:centers_app/core/error/failure_message.dart';
import 'package:centers_app/core/money/money.dart';
import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/core/scan_feedback.dart';
import 'package:centers_app/core/security/platform_security.dart';
import 'package:centers_app/core/theme/app_colors.dart';
import 'package:centers_app/core/time/center_time.dart';
import 'package:centers_app/core/uuid.dart';
import 'package:centers_app/core/widgets/actions.dart';
import 'package:centers_app/core/widgets/form_dialog.dart';
import 'package:centers_app/features/attendance/domain/attendance_models.dart';
import 'package:centers_app/features/attendance/presentation/attendance_providers.dart';
import 'package:centers_app/features/attendance/presentation/offline_bar.dart';
import 'package:centers_app/features/auth/presentation/app_lock.dart';
import 'package:centers_app/features/centers/domain/center_models.dart';
import 'package:centers_app/features/centers/presentation/center_providers.dart';
import 'package:centers_app/features/payments/presentation/collect_dialog.dart';
import 'package:centers_app/features/payments/presentation/payment_providers.dart';
import 'package:centers_app/features/students/presentation/scan_screen.dart';
import 'package:centers_app/features/students/presentation/student_providers.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

/// One attempt to record somebody. Sending it again keeps its event id.
typedef _Attempt = ({RecordTarget target, String eventId, Unpaid unpaid});

/// Records one student after another by card or typed number. The camera never
/// stops; the band under it says what happened to the last one.
class AttendanceScanScreen extends ConsumerStatefulWidget {
  const new({required this.sessionId, super.key});

  final String sessionId;

  @override
  ConsumerState<AttendanceScanScreen> createState() => _State();
}

class _State extends ConsumerState<AttendanceScanScreen> {
  final _repeats = RepeatFilter();
  final _number = TextEditingController();
  bool _busy = false;

  /// Taking money on top of the camera, which waits.
  bool _paying = false;
  _Attempt? _last;
  Result<RecordOutcome>? _result;
  int _recorded = 0;

  @override
  void dispose() {
    _number.dispose();
    super.dispose();
  }

  void _scanned(String code) {
    if (_busy || _paying || !_repeats.accept(code)) return;
    // Nobody touches the screen while scanning, but the phone is in use.
    ref.read(appLockProvider.notifier).activity();
    _send((target: ByCard(code), eventId: newUuid(), unpaid: Unpaid.ask))
        .ignore();
  }

  void _typed() {
    final number = int.tryParse(_number.text.trim());
    if (number == null || _busy) return;
    _number.clear();
    _send((target: ByNumber(number), eventId: newUuid(), unpaid: Unpaid.ask))
        .ignore();
  }

  Future<void> _send(_Attempt attempt) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _last = attempt;
      _result = null;
    });
    final result = await ref
        .read(attendanceRepositoryProvider)
        .record(
          widget.sessionId,
          attempt.target,
          eventId: attempt.eventId,
          unpaid: attempt.unpaid,
        );
    if (!mounted) return;
    final ok =
        result is Ok<RecordOutcome> &&
        (result.value.result == RecordResult.recorded ||
            result.value.result == RecordResult.already);
    ok ? ScanFeedback.good() : ScanFeedback.bad();
    setState(() {
      _busy = false;
      _result = result;
      if (result case Ok(value: RecordOutcome(result: RecordResult.recorded))) {
        _recorded++;
      }
    });
  }

  /// The same student again, now with an answer about the money.
  void _decide(RecordOutcome o, Unpaid unpaid) {
    final last = _last;
    if (last == null) return;
    _send((
      target: ById(
        o.student!.id,
        method: last.target is ByCard
            ? AttendanceMethod.scan
            : AttendanceMethod.typed,
      ),
      eventId: last.eventId,
      unpaid: unpaid,
    )).ignore();
  }

  Future<void> _undo(RecordOutcome o) async {
    if (_busy) return;
    final l10n = AppLocalizations.of(context);
    setState(() => _busy = true);
    final result = await ref
        .read(attendanceRepositoryProvider)
        .correct(widget.sessionId, o.student!.id, null, l10n.undoReason);
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (result is Ok) {
        _result = null;
        _recorded--;
      }
    });
    reportResult(context, result, l10n.undone, forbidden: l10n.undoTooLate);
  }

  Future<void> _enroll(RecordOutcome o, SessionSheet sheet) async {
    if (_busy) return;
    setState(() => _busy = true);
    final result = await ref.read(studentRepositoryProvider).enroll(
      o.student!.id,
      (subjectId: sheet.subjectId, groupId: sheet.groupId),
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (result is Ok) {
      studentChanged(ref, o.student!.id);
      _decide(o, Unpaid.ask);
    } else {
      reportResult(context, result, '');
    }
  }

  /// Sells him a subscription, then records him again with it.
  Future<void> _subscribe(RecordOutcome o, SessionSheet sheet) async {
    if (_busy || _paying) return;
    setState(() => _paying = true);
    final sold = await context.push<bool>(
      PaymentRoutes.sell(o.student!.id, subject: sheet.subjectId),
    );
    if (!mounted) return;
    setState(() => _paying = false);
    if (sold ?? false) _decide(o, Unpaid.ask);
  }

  /// Everything he owes, by any method.
  Future<void> _collect(RecordOutcome o) async {
    if (_busy || _paying) return;
    setState(() => _paying = true);
    final paid = await collectMoney(
      context,
      ref,
      studentId: o.student!.id,
      name: o.student!.name,
      due: o.due!,
    );
    if (!mounted) return;
    setState(() {
      _paying = false;
      // What the banner says about the money is no longer true.
      if (paid) _result = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final sheet = switch (ref.watch(sheetProvider(widget.sessionId)).value) {
      Ok(:final value) => value,
      _ => null,
    };
    final last = _last;
    return SecureScreen(
      child: Scaffold(
        appBar: AppBar(
          title: Text(sheet?.session.title ?? l10n.scanAttendance),
        ),
        body: SafeArea(
          child: Column(
            children: [
              const OfflineBar(short: true),
              Expanded(child: ref.watch(scannerViewProvider)(_scanned)),
              if (_busy) const LinearProgressIndicator(),
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.sizeOf(context).height * .45,
                ),
                child: SingleChildScrollView(
                  child: _Banner(
                    result: _result,
                    staff: ref.watch(centerIdProvider) != null,
                    canCollect: canDo(ref, StaffPermission.paymentsCollect),
                    onRetry: last == null || _busy ? null : () => _send(last),
                    onDecide: _busy ? null : _decide,
                    onUndo: _busy ? null : _undo,
                    onCollect: _busy ? null : _collect,
                    onSubscribe: sheet == null || _busy
                        ? null
                        : (o) => _subscribe(o, sheet),
                    onEnroll:
                        sheet != null &&
                            !_busy &&
                            canDo(ref, StaffPermission.studentsWrite)
                        ? (o) => _enroll(o, sheet)
                        : null,
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                child: Row(
                  spacing: 8,
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _number,
                        keyboardType: TextInputType.number,
                        inputFormatters: const [WesternDigits()],
                        textInputAction: TextInputAction.done,
                        decoration: InputDecoration(
                          labelText: l10n.scanNumberLabel,
                          helperText: l10n.scannedCount(_recorded),
                        ),
                        onEditingComplete: _typed,
                      ),
                    ),
                    FilledButton(
                      onPressed: _busy ? null : _typed,
                      child: Text(l10n.recordNumber),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// What happened, readable from arm's length: color, sign and words.
class _Banner extends StatelessWidget {
  const new({
    required this.result,
    required this.staff,
    required this.canCollect,
    required this.onRetry,
    required this.onDecide,
    required this.onUndo,
    required this.onCollect,
    required this.onSubscribe,
    required this.onEnroll,
  });

  final Result<RecordOutcome>? result;
  final bool staff;
  final bool canCollect;
  final VoidCallback? onRetry;
  final void Function(RecordOutcome o, Unpaid unpaid)? onDecide;
  final ValueChanged<RecordOutcome>? onUndo;
  final ValueChanged<RecordOutcome>? onCollect;
  final ValueChanged<RecordOutcome>? onSubscribe;
  final ValueChanged<RecordOutcome>? onEnroll;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = Theme.of(context).colorScheme;
    String money(RecordOutcome o) =>
        o.price?.format(locale: l10n.localeName) ?? '';

    final (
      Color? color,
      Color? ink,
      IconData? icon,
      String title,
    ) = switch (result) {
      null => (null, null, null, l10n.scanHint),
      Err(failure: ConflictFailure()) => (
        colors.error,
        colors.onError,
        Icons.lock,
        l10n.sessionNotOpen,
      ),
      Err(:final failure) => (
        colors.error,
        colors.onError,
        Icons.error,
        failureMessage(l10n, failure),
      ),
      Ok(value: final o) => switch (o.result) {
        RecordResult.recorded => (
          AppColors.success,
          AppColors.white,
          o.waiting ? Icons.cloud_upload : Icons.check_circle,
          o.waiting ? l10n.resultWaiting : l10n.resultRecorded,
        ),
        RecordResult.already => (
          AppColors.primary,
          AppColors.white,
          Icons.info,
          switch (o.at) {
            final at? => l10n.resultAlreadyAt(
              CenterTime().time(at, l10n.localeName),
            ),
            null => l10n.resultAlready,
          },
        ),
        RecordResult.mustPay => (
          AppColors.accent,
          AppColors.onAccent,
          Icons.payments,
          l10n.resultMustPay(money(o)),
        ),
        RecordResult.noSubscription => (
          colors.error,
          colors.onError,
          Icons.block,
          staff ? l10n.resultNoSubscription : l10n.resultSeeOffice,
        ),
        RecordResult.notInSubject => (
          colors.error,
          colors.onError,
          Icons.person_off,
          l10n.resultNotInSubject,
        ),
        RecordResult.notFound => (
          colors.error,
          colors.onError,
          Icons.search_off,
          l10n.resultUnknown,
        ),
        RecordResult.notOnPhone => (
          colors.error,
          colors.onError,
          Icons.cloud_off,
          l10n.resultNotOnPhone,
        ),
      },
    };
    final o = switch (result) {
      Ok(:final value) => value,
      _ => null,
    };
    final buttons = OutlinedButton.styleFrom(
      foregroundColor: ink,
      side: ink == null ? null : BorderSide(color: ink),
      minimumSize: const Size(64, 48),
    );
    return Semantics(
      liveRegion: true,
      container: true,
      child: Container(
        width: double.infinity,
        color: color,
        padding: const EdgeInsets.all(16),
        child: DefaultTextStyle.merge(
          style: TextStyle(color: ink),
          textAlign: TextAlign.center,
          child: Column(
            spacing: 6,
            children: [
              if (o?.student case final s?)
                Text(
                  '${s.name} · ${s.number}',
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                spacing: 8,
                children: [
                  if (icon != null) Icon(icon, color: ink, size: 28),
                  Flexible(
                    child: Text(title, style: const TextStyle(fontSize: 18)),
                  ),
                ],
              ),
              if (o != null)
                for (final line in _details(l10n, o)) Text(line),
              if (result is Err && onRetry != null)
                OutlinedButton(
                  style: buttons,
                  onPressed: onRetry,
                  child: Text(l10n.retry),
                ),
              if (o != null)
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  alignment: WrapAlignment.center,
                  children: [
                    if (o.result == RecordResult.mustPay) ...[
                      if (canCollect)
                        FilledButton(
                          style: FilledButton.styleFrom(
                            backgroundColor: AppColors.primary,
                            foregroundColor: AppColors.white,
                          ),
                          onPressed: onDecide == null
                              ? null
                              : () => onDecide!(o, Unpaid.paidCash),
                          child: Text(l10n.collectAmount(money(o))),
                        ),
                      OutlinedButton(
                        style: buttons,
                        onPressed: onDecide == null
                            ? null
                            : () => onDecide!(o, Unpaid.letIn),
                        child: Text(l10n.letIn),
                      ),
                    ],
                    if (canCollect &&
                        staff &&
                        (o.result == RecordResult.mustPay ||
                            o.result == RecordResult.noSubscription))
                      OutlinedButton(
                        style: buttons,
                        onPressed: onSubscribe == null
                            ? null
                            : () => onSubscribe!(o),
                        child: Text(l10n.makeSubscription),
                      ),
                    if (canCollect &&
                        !o.waiting &&
                        (o.result == RecordResult.recorded ||
                            o.result == RecordResult.already) &&
                        !(o.due ?? Money.zero).isZero)
                      OutlinedButton(
                        style: buttons,
                        onPressed: onCollect == null
                            ? null
                            : () => onCollect!(o),
                        child: Text(l10n.collectDues),
                      ),
                    // Money at the door is given back with a refund, not here.
                    if (o.result == RecordResult.recorded &&
                        o.receipt == null &&
                        o.cash == null)
                      TextButton(
                        style: TextButton.styleFrom(foregroundColor: ink),
                        onPressed: onUndo == null ? null : () => onUndo!(o),
                        child: Text(l10n.undoRecord),
                      ),
                    if (o.result == RecordResult.notInSubject &&
                        o.student != null &&
                        onEnroll != null)
                      OutlinedButton(
                        style: buttons,
                        onPressed: () => onEnroll!(o),
                        child: Text(l10n.addToSubject),
                      ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }

  List<String> _details(AppLocalizations l10n, RecordOutcome o) {
    final due = o.due;
    return [
      if (o.otherGroup) l10n.otherGroupMark,
      if (o.result == RecordResult.mustPay) l10n.resultMustPayHint,
      if (o.result == RecordResult.noSubscription && staff)
        l10n.resultNoSubscriptionHint,
      if (o.result == RecordResult.notOnPhone) l10n.resultNotOnPhoneHint,
      if (o.receipt case final number?) l10n.paidReceipt(number),
      if (o.cash case final cash?)
        l10n.cashWaiting(cash.format(locale: l10n.localeName)),
      if (o.perSession && o.receipt == null && o.cash == null)
        l10n.paidThisSession,
      if (o.sessionsLeft case final left?)
        l10n.sessionsLeft(left)
      else if (o.subscribed && o.endsOn != null)
        l10n.subscribedUntil(o.endsOn!),
      if (o.ending) l10n.subscriptionEnding,
      if (due != null && !due.isZero)
        l10n.owes(due.format(locale: l10n.localeName)),
    ];
  }
}
