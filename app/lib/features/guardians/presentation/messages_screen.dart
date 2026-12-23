import 'package:centers_app/core/widgets/actions.dart';
import 'package:centers_app/core/widgets/data_page.dart';
import 'package:centers_app/core/widgets/stat_grid.dart';
import 'package:centers_app/features/catalog/presentation/schedule_text.dart';
import 'package:centers_app/features/guardians/domain/message_models.dart';
import 'package:centers_app/features/guardians/presentation/message_providers.dart';
import 'package:centers_app/features/payments/presentation/payment_providers.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

/// What goes to guardians, who agreed, and how this month went.
class MessagesScreen extends ConsumerWidget {
  const new({super.key});

  Future<void> _save(
    BuildContext context,
    WidgetRef ref,
    MessageSwitches switches,
  ) async {
    final done = AppLocalizations.of(context).saved;
    final result = await ref
        .read(messageRepositoryProvider)
        .saveSwitches(switches);
    if (!context.mounted) return;
    if (reportResult(context, result, done)) {
      ref.invalidate(messagesHomeProvider);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    Future<void> open(String route) async {
      await context.push(route);
      ref.invalidate(messagesHomeProvider);
    }

    return DataPage<MessagesHome>(
      title: l10n.guardianMessages,
      value: ref.watch(messagesHomeProvider),
      onRefresh: () => ref.invalidate(messagesHomeProvider),
      builder: (context, h) {
        final s = h.switches;
        final month = h.month;
        return [
          if (!h.enabled)
            Card(
              margin: const EdgeInsets.all(16),
              child: ListTile(
                leading: const Icon(Icons.info_outline),
                title: Text(l10n.whatsappOff),
                subtitle: Text(l10n.whatsappOffBody),
              ),
            )
          else if (!h.ready)
            ListTile(
              leading: const Icon(Icons.info_outline),
              title: Text(l10n.whatsappNotReady),
            ),
          SectionTitle(l10n.consentsTitle),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text(l10n.consentsHint),
          ),
          for (final state in ConsentState.values)
            ListTile(
              title: Text(l10n.consentState(state)),
              subtitle: Text(l10n.studentsNumber(h.consents[state]!)),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => open(MessageRoutes.consents(state)),
            ),
          SectionTitle(l10n.whatGetsSent),
          SwitchListTile(
            title: Text(l10n.weeklyReportSwitch),
            subtitle: Text(
              l10n.weeklyReportWhen(weekdayName(l10n, h.weekday), h.time),
            ),
            value: s.weekly,
            onChanged: (on) => _save(context, ref, (
              weekly: on,
              absence: s.absence,
              ending: s.ending,
            )),
          ),
          SwitchListTile(
            title: Text(l10n.absenceSwitch),
            subtitle: Text(l10n.absenceSwitchHint),
            value: s.absence,
            onChanged: (on) => _save(context, ref, (
              weekly: s.weekly,
              absence: on,
              ending: s.ending,
            )),
          ),
          SwitchListTile(
            title: Text(l10n.endingSwitch),
            subtitle: Text(l10n.endingSwitchHint),
            value: s.ending,
            onChanged: (on) => _save(context, ref, (
              weekly: s.weekly,
              absence: s.absence,
              ending: on,
            )),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text(l10n.quietHours),
          ),
          ListTile(
            leading: const Icon(Icons.visibility_outlined),
            title: Text(l10n.weeklyPreview),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push(MessageRoutes.preview),
          ),
          SectionTitle(l10n.messagesThisMonth),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: StatGrid([
              (l10n.messagesSent, '${month.sent}'),
              (l10n.messagesDelivered, '${month.delivered}'),
              (l10n.messagesFailed, '${month.failed}'),
              (l10n.messagesCost, l10n.money(month.cost)),
            ]),
          ),
          InfoTile(l10n.messagePrice, l10n.money(h.price)),
          ListTile(
            leading: const Icon(Icons.forum_outlined),
            title: Text(l10n.messageLog),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => open(MessageRoutes.log),
          ),
        ];
      },
    );
  }
}

/// The weekly report as a guardian would read it.
class WeeklyPreviewScreen extends ConsumerWidget {
  const new({this.studentId, super.key});

  final String? studentId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final provider = weeklyPreviewProvider(studentId);
    return DataPage<String?>(
      title: l10n.weeklyPreview,
      value: ref.watch(provider),
      onRefresh: () => ref.invalidate(provider),
      isEmpty: (text) => text == null,
      emptyMessage: l10n.weeklyPreviewEmpty,
      builder: (context, text) => [
        Padding(
          padding: const EdgeInsets.all(16),
          child: Text(l10n.weeklyPreviewHint),
        ),
        Card(
          margin: const EdgeInsets.symmetric(horizontal: 16),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Text(text ?? ''),
          ),
        ),
      ],
    );
  }
}
