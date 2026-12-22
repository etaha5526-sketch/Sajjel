import 'package:centers_app/core/security/platform_security.dart';
import 'package:centers_app/core/time/center_time.dart';
import 'package:centers_app/core/widgets/actions.dart';
import 'package:centers_app/core/widgets/async_result_view.dart';
import 'package:centers_app/features/attendance/domain/offline_attendance.dart';
import 'package:centers_app/features/attendance/presentation/attendance_providers.dart';
import 'package:centers_app/features/centers/presentation/center_providers.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

/// Records made without internet: what the server did not take and why, then
/// what still waits to be sent.
class UnsentScreen extends ConsumerStatefulWidget {
  const new({super.key});

  @override
  ConsumerState<UnsentScreen> createState() => _UnsentScreenState();
}

class _UnsentScreenState extends ConsumerState<UnsentScreen> {
  bool _busy = false;

  OfflineAttendance get _offline => ref.read(offlineAttendanceProvider);

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    await action();
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _dismiss(LocalRecord r) async {
    final l10n = AppLocalizations.of(context);
    final cash = r.cash?.format(locale: l10n.localeName);
    final sure = await confirmAction(
      context,
      title: l10n.dismissRecord,
      body: cash != null
          ? l10n.dismissCashBody(r.student.name, cash)
          : l10n.dismissRecordBody(r.student.name),
      action: l10n.dismissRecord,
    );
    if (sure) _offline.dismiss(r.id);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final (:offline, :records) = ref.watch(outboxProvider);
    final review = [
      for (final r in records)
        if (r.problem != null) r,
    ];
    final waiting = [
      for (final r in records)
        if (r.problem == null) r,
    ];
    return SecureScreen(
      child: Scaffold(
        appBar: AppBar(title: Text(l10n.unsentTitle)),
        bottomNavigationBar: waiting.isEmpty
            ? null
            : SafeArea(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: FilledButton.icon(
                    onPressed: _busy ? null : () => _run(_offline.sync),
                    icon: const Icon(Icons.sync),
                    label: Text(l10n.sendNow),
                  ),
                ),
              ),
        body: SafeArea(
          child: Column(
            children: [
              if (_busy) const LinearProgressIndicator(),
              Expanded(
                child: records.isEmpty
                    ? EmptyView(message: l10n.nothingUnsent)
                    : CustomScrollView(
                        slivers: [
                          if (offline)
                            SliverToBoxAdapter(
                              child: ListTile(
                                leading: const Icon(Icons.cloud_off),
                                title: Text(l10n.offlineNotice),
                              ),
                            ),
                          if (review.isNotEmpty) ...[
                            SliverToBoxAdapter(
                              child: SectionTitle(l10n.needsReview),
                            ),
                            SliverList.builder(
                              itemCount: review.length,
                              itemBuilder: (_, i) => _ReviewCard(
                                review[i],
                                onAgain: _busy
                                    ? null
                                    : () => _run(
                                        () => _offline.tryAgain(review[i].id),
                                      ),
                                onDismiss: _busy
                                    ? null
                                    : () => _dismiss(review[i]),
                              ),
                            ),
                          ],
                          if (waiting.isNotEmpty) ...[
                            SliverToBoxAdapter(
                              child: SectionTitle(l10n.waitingToSend),
                            ),
                            SliverList.builder(
                              itemCount: waiting.length,
                              itemBuilder: (_, i) => ListTile(
                                leading: const Icon(Icons.cloud_upload),
                                title: Text(_name(waiting[i])),
                                subtitle: Text(_where(l10n, waiting[i])),
                              ),
                            ),
                          ],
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

String _name(LocalRecord r) => '${r.student.name} · ${r.student.number}';

String _where(AppLocalizations l10n, LocalRecord r) {
  final time = CenterTime();
  final date = time.date(r.at, l10n.localeName);
  return [
    r.sessionTitle,
    '$date ${time.time(r.at, l10n.localeName)}',
    if (r.cash case final cash?)
      l10n.cashTaken(cash.format(locale: l10n.localeName)),
  ].join('\n');
}

class _ReviewCard extends ConsumerWidget {
  const new(this.record, {required this.onAgain, required this.onDismiss});

  final LocalRecord record;
  final VoidCallback? onAgain;
  final VoidCallback? onDismiss;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final staff = ref.watch(centerIdProvider) != null;
    final (reason, hint) = switch (record.problem!) {
      SyncProblem.noSubscription when !staff => (l10n.resultSeeOffice, null),
      SyncProblem.noSubscription => (
        l10n.resultNoSubscription,
        l10n.problemNoSubscriptionHint,
      ),
      SyncProblem.notInSubject => (
        l10n.resultNotInSubject,
        l10n.problemNotInSubjectHint,
      ),
      SyncProblem.notFound => (l10n.problemNotFound, null),
      SyncProblem.sessionNotFound => (l10n.problemSessionNotFound, null),
      SyncProblem.sessionCancelled => (l10n.problemSessionCancelled, null),
      SyncProblem.sessionClosed => (
        l10n.problemSessionClosed,
        l10n.problemSessionClosedHint,
      ),
      SyncProblem.tooOld => (l10n.problemTooOld, null),
      SyncProblem.cashLeft => (l10n.problemCashLeft, l10n.problemCashLeftHint),
      SyncProblem.refused => (l10n.problemRefused, null),
    };
    final colors = Theme.of(context).colorScheme;
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 8,
          children: [
            Text(_name(record), style: Theme.of(context).textTheme.titleMedium),
            Text(_where(l10n, record)),
            Row(
              spacing: 8,
              children: [
                Icon(Icons.report_problem, color: colors.error),
                Expanded(
                  child: Text(reason, style: TextStyle(color: colors.error)),
                ),
              ],
            ),
            if (hint != null) Text(hint),
            Row(
              spacing: 8,
              children: [
                Expanded(
                  child: FilledButton(
                    onPressed: onAgain,
                    child: Text(l10n.tryAgain),
                  ),
                ),
                Expanded(
                  child: OutlinedButton(
                    onPressed: onDismiss,
                    child: Text(l10n.dismissRecord),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
