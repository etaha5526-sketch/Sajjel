import 'package:centers_app/core/widgets/actions.dart';
import 'package:centers_app/core/widgets/data_page.dart';
import 'package:centers_app/features/admin/admin_router.dart';
import 'package:centers_app/features/admin/domain/admin_models.dart';
import 'package:centers_app/features/admin/presentation/admin_providers.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

/// The WhatsApp add-on: the platform switch, the texts and who uses it.
class WhatsappScreen extends ConsumerWidget {
  const new({super.key});

  Future<void> _switch(
    BuildContext context,
    WidgetRef ref, {
    required bool on,
  }) async {
    final l10n = AppLocalizations.of(context);
    final title = on ? l10n.adminWhatsappStart : l10n.adminWhatsappStop;
    final sure = await confirmAction(
      context,
      title: title,
      body: on ? l10n.adminWhatsappStartBody : l10n.adminWhatsappStopBody,
      action: title,
    );
    if (!sure || !context.mounted) return;
    final result = await ref
        .read(adminRepositoryProvider)
        .setWhatsapp(enabled: on);
    if (!context.mounted) return;
    if (reportResult(context, result, l10n.saved)) {
      ref.invalidate(whatsappProvider);
    }
  }

  Future<void> _approve(
    BuildContext context,
    WidgetRef ref,
    MessageTemplate t, {
    required bool approved,
  }) async {
    final l10n = AppLocalizations.of(context);
    if (approved) {
      final sure = await confirmAction(
        context,
        title: l10n.templateApproved,
        body: l10n.templateApprovedBody,
        action: l10n.templateApproved,
      );
      if (!sure || !context.mounted) return;
    }
    final result = await ref
        .read(adminRepositoryProvider)
        .setTemplateApproved(t.id, approved: approved);
    if (!context.mounted) return;
    if (reportResult(context, result, l10n.saved)) {
      ref.invalidate(whatsappProvider);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    Future<void> copy(String text) async {
      await Clipboard.setData(ClipboardData(text: text));
      if (!context.mounted) return;
      ScaffoldMessenger.of(context)
        ..removeCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(l10n.copied)));
    }

    return DataPage<WhatsappOverview>(
      title: l10n.adminWhatsapp,
      value: ref.watch(whatsappProvider),
      onRefresh: () => ref.invalidate(whatsappProvider),
      builder: (context, w) => [
        SwitchListTile(
          title: Text(l10n.adminWhatsappSwitch),
          subtitle: Text(l10n.adminWhatsappHint),
          value: w.enabled,
          onChanged: (on) => _switch(context, ref, on: on),
        ),
        if (!w.connected)
          ListTile(
            leading: const Icon(Icons.link_off),
            title: Text(l10n.adminWhatsappNotLinked),
          ),
        InfoTile(l10n.messagesInQueue, '${w.waiting}'),
        SectionTitle(l10n.templatesTitle),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Text(l10n.templatesHint),
        ),
        for (final t in w.templates)
          Card(
            margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Text(
                      t.name,
                      textDirection: TextDirection.ltr,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                    child: Text(t.body),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Wrap(
                      children: [
                        TextButton.icon(
                          onPressed: () => copy(t.name),
                          icon: const Icon(Icons.copy),
                          label: Text(l10n.copyName),
                        ),
                        TextButton.icon(
                          onPressed: () => copy(t.body),
                          icon: const Icon(Icons.copy),
                          label: Text(l10n.copyText),
                        ),
                      ],
                    ),
                  ),
                  SwitchListTile(
                    title: Text(l10n.templateApproved),
                    value: t.approved,
                    onChanged: (on) => _approve(context, ref, t, approved: on),
                  ),
                ],
              ),
            ),
          ),
        SectionTitle(l10n.whatsappCenters),
        if (w.centers.isEmpty) ListTile(title: Text(l10n.noWhatsappCenters)),
        for (final c in w.centers)
          ListTile(
            title: Text(c.name),
            subtitle: Text(
              l10n.whatsappCenterLine(
                c.sent,
                c.failed,
                c.cost.format(locale: l10n.localeName),
              ),
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push(AdminRoutes.center(c.id)),
          ),
      ],
    );
  }
}
