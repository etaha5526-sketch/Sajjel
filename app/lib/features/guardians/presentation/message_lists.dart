import 'package:centers_app/core/security/platform_security.dart';
import 'package:centers_app/core/time/center_time.dart';
import 'package:centers_app/core/widgets/actions.dart';
import 'package:centers_app/core/widgets/paged_list.dart';
import 'package:centers_app/features/centers/domain/center_models.dart';
import 'package:centers_app/features/centers/presentation/center_providers.dart';
import 'package:centers_app/features/guardians/domain/message_models.dart';
import 'package:centers_app/features/guardians/domain/message_repository.dart';
import 'package:centers_app/features/guardians/presentation/message_providers.dart';
import 'package:centers_app/features/payments/presentation/payment_providers.dart';
import 'package:centers_app/features/students/presentation/student_providers.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

/// Students by their guardians' answer; a tap opens the student, where the
/// consent is recorded.
class ConsentsScreen extends ConsumerStatefulWidget {
  const new({required this.state, super.key});

  final ConsentState state;

  @override
  ConsumerState<ConsentsScreen> createState() => _ConsentsState();
}

class _ConsentsState extends ConsumerState<ConsentsScreen> {
  final _list = GlobalKey<PagedListState<ConsentRow>>();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final open =
        canDo(ref, StaffPermission.studentsRead) ||
        canDo(ref, StaffPermission.studentsWrite) ||
        canDo(ref, StaffPermission.guardiansManage);
    return SecureScreen(
      child: Scaffold(
        appBar: AppBar(title: Text(l10n.consentState(widget.state))),
        body: SafeArea(
          child: PagedList<ConsentRow>(
            key: _list,
            pageSize: MessageRepository.pageSize,
            emptyMessage: l10n.nobodyHere,
            load: (after) => ref
                .read(messageRepositoryProvider)
                .consents(widget.state, after: after),
            itemBuilder: (context, r) => ListTile(
              title: Text('${r.name} · ${r.number}'),
              subtitle: r.guardian == null
                  ? null
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(r.guardian!),
                        if (r.phone case final phone?)
                          Text(phone, textDirection: TextDirection.ltr),
                        if (r.stoppedAt case final at?)
                          Text(
                            l10n.guardianStopped(
                              CenterTime().date(at, l10n.localeName),
                            ),
                          ),
                      ],
                    ),
              trailing: open ? const Icon(Icons.chevron_right) : null,
              onTap: open
                  ? () async {
                      await context.push(StudentRoutes.student(r.studentId));
                      await _list.currentState?.refresh();
                    }
                  : null,
            ),
          ),
        ),
      ),
    );
  }
}

/// Every message, newest first, with what became of it.
class MessageLogScreen extends ConsumerStatefulWidget {
  const new({super.key});

  @override
  ConsumerState<MessageLogScreen> createState() => _MessageLogState();
}

class _MessageLogState extends ConsumerState<MessageLogScreen> {
  MessageFilter? _filter;
  int _round = 0;
  final _time = CenterTime();

  Future<void> _retry(MessageRow m) async {
    final l10n = AppLocalizations.of(context);
    final sure = await confirmAction(
      context,
      title: l10n.sendAgain,
      body: [
        if (m.mayHaveArrived) l10n.sendAgainTwice,
        l10n.sendAgainBody(m.guardian),
      ].join('\n\n'),
      action: l10n.sendAgain,
    );
    if (!sure || !mounted) return;
    final result = await ref.read(messageRepositoryProvider).retry(m.id);
    if (!mounted) return;
    reportResult(
      context,
      result,
      l10n.sendAgainDone,
      conflict: l10n.sendAgainConflict,
    );
    setState(() => _round++);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return SecureScreen(
      child: Scaffold(
        appBar: AppBar(title: Text(l10n.messageLog)),
        body: SafeArea(
          child: Column(
            children: [
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.all(16),
                child: Row(
                  spacing: 8,
                  children: [
                    for (final f in [null, ...MessageFilter.values])
                      ChoiceChip(
                        label: Text(
                          f == null ? l10n.everyone : l10n.messageFilter(f),
                        ),
                        selected: _filter == f,
                        onSelected: (_) => setState(() => _filter = f),
                      ),
                  ],
                ),
              ),
              Expanded(
                child: PagedList<MessageRow>(
                  key: ValueKey((_filter, _round)),
                  pageSize: MessageRepository.pageSize,
                  emptyMessage: l10n.noMessages,
                  load: (after) => ref
                      .read(messageRepositoryProvider)
                      .log(_filter, after: after),
                  itemBuilder: (context, m) => _tile(l10n, m),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _tile(AppLocalizations l10n, MessageRow m) {
    final at = DateTime.parse(m.createdAt);
    final locale = l10n.localeName;
    return ListTile(
      leading: Icon(switch (m.status) {
        MessageStatus.pending || MessageStatus.sending => Icons.schedule,
        MessageStatus.sent => Icons.check,
        MessageStatus.delivered || MessageStatus.read => Icons.done_all,
        MessageStatus.skipped => Icons.block,
        MessageStatus.dead => Icons.error_outline,
      }),
      title: Text('${l10n.messageKind(m.kind)} · ${m.student}'),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l10n.messageStatus(m)),
          Text(
            [
              l10n.toGuardian(m.guardian),
              '${_time.date(at, locale)} ${_time.time(at, locale)}',
              if (!m.cost.isZero) l10n.money(m.cost),
            ].join(' · '),
          ),
        ],
      ),
      trailing: m.canRetry
          ? IconButton(
              tooltip: l10n.sendAgain,
              icon: const Icon(Icons.refresh),
              onPressed: () => _retry(m),
            )
          : null,
    );
  }
}
