import 'package:centers_app/core/error/failure.dart';
import 'package:centers_app/core/money/percent.dart';
import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/core/time/center_time.dart';
import 'package:centers_app/core/widgets/actions.dart';
import 'package:centers_app/core/widgets/data_page.dart';
import 'package:centers_app/core/widgets/form_dialog.dart';
import 'package:centers_app/core/widgets/icon_badge.dart';
import 'package:centers_app/features/catalog/domain/catalog_models.dart';
import 'package:centers_app/features/catalog/presentation/catalog_providers.dart';
import 'package:centers_app/features/centers/domain/center_models.dart';
import 'package:centers_app/features/centers/presentation/center_providers.dart';
import 'package:centers_app/features/teachers/domain/teacher_models.dart';
import 'package:centers_app/features/teachers/presentation/teacher_providers.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

String invitationStatusLabel(
  AppLocalizations l10n,
  TeacherInvitation i,
  DateTime now,
) => switch (i.status) {
  InvitationStatus.pending =>
    i.isOpen(now)
        ? l10n.invitationPending(
            CenterTime().date(i.expiresAt, l10n.localeName),
          )
        : l10n.invitationExpired,
  InvitationStatus.accepted => l10n.invitationAccepted,
  InvitationStatus.rejected => l10n.invitationRejected,
  InvitationStatus.cancelled => l10n.invitationCancelled,
  InvitationStatus.expired => l10n.invitationExpired,
};

/// The center's teachers, their shares (owner only) and invitations.
class CenterTeachersScreen extends ConsumerWidget {
  const new({super.key});

  void _reload(WidgetRef ref) => ref
    ..invalidate(centerTeachersProvider)
    ..invalidate(centerTeachingProvider);

  Future<void> _invite(
    BuildContext context,
    WidgetRef ref, {
    required bool owner,
  }) async {
    final l10n = AppLocalizations.of(context);
    final repo = ref.read(teacherRepositoryProvider);
    final owner =
        ref.read(centerAccessProvider).value is Ok<CenterAccess> &&
        isOwner(ref);
    var code = '';
    final found = await showFormDialog<String>(
      context,
      title: l10n.inviteTeacher,
      action: l10n.next,
      fields: (_) => [
        FormInput(
          label: l10n.teacherIdLabel,
          ltr: true,
          helper: l10n.inviteCodeHint,
          validator: FormRules.length(l10n, min: 1),
          onChanged: (v) => code = v,
        ),
      ],
      save: () async => switch (await repo.lookup(code.trim())) {
        Ok(value: final String name) => Ok(name),
        Ok() => const Err(NotFoundFailure()),
        Err(:final failure) => Err(failure),
      },
    );
    if (found == null || !context.mounted) return;
    var share = '';
    final sent = await showFormDialog<InviteOutcome>(
      context,
      title: l10n.inviteTeacher,
      action: l10n.sendInvitation,
      fields: (_) => [
        Text(l10n.inviteConfirm(found.value)),
        if (owner)
          FormInput(
            label: l10n.teacherShareLabel,
            numeric: true,
            helper: l10n.teacherShareHint,
            validator: FormRules.percent(l10n, optional: true),
            onChanged: (v) => share = v,
          ),
      ],
      save: () => repo.invite(
        code.trim(),
        shareBp: share.trim().isEmpty ? null : parsePercent(share),
      ),
    );
    if (sent == null || !context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(switch (sent.value) {
          InviteOutcome.invited => l10n.invitationSent,
          InviteOutcome.notFound => l10n.failureNotFound,
          InviteOutcome.alreadyMember => l10n.teacherAlreadyMember,
          InviteOutcome.alreadyInvited => l10n.teacherAlreadyInvited,
          InviteOutcome.rateLimited => l10n.failureRateLimited,
        }),
      ),
    );
    _reload(ref);
  }

  Future<void> _share(
    BuildContext context,
    WidgetRef ref,
    TeacherOption teacher,
    int? current,
  ) async {
    final l10n = AppLocalizations.of(context);
    final loaded = await ref.read(subjectsProvider.future);
    if (!context.mounted) return;
    final subjects = switch (loaded) {
      Ok(:final value) => [
        for (final s in value)
          if (s.teacherId == teacher.id) s,
      ],
      Err() => const <Subject>[],
    };
    final today = centerToday();
    final month = DateTime.utc(
      int.parse(today.substring(0, 4)),
      int.parse(today.substring(5, 7)) + 1,
    );
    final nextMonth = month.toIso8601String().substring(0, 10);
    var share = current == null ? '' : percentText(current);
    String? subject;
    var from = today;
    final saved = await showFormDialog<void>(
      context,
      title: l10n.shareOf(teacher.name),
      fields: (update) => [
        if (subjects.isNotEmpty)
          DropdownButtonFormField<String?>(
            initialValue: subject,
            isExpanded: true,
            decoration: InputDecoration(labelText: l10n.shareScopeLabel),
            items: [
              DropdownMenuItem(child: Text(l10n.allHisSubjects)),
              for (final s in subjects)
                DropdownMenuItem(value: s.id, child: Text(s.title)),
            ],
            onChanged: (v) => update(() => subject = v),
          ),
        FormInput(
          label: l10n.teacherShareLabel,
          initial: share,
          numeric: true,
          helper: subject == null ? null : l10n.shareBackToGeneral,
          validator: (v) =>
              FormRules.percent(l10n, optional: subject != null)(v),
          onChanged: (v) => share = v,
        ),
        DropdownButtonFormField<String>(
          initialValue: from,
          isExpanded: true,
          decoration: InputDecoration(labelText: l10n.startsLabel),
          items: [
            DropdownMenuItem(value: today, child: Text(l10n.fromToday)),
            DropdownMenuItem(
              value: nextMonth,
              child: Text(l10n.fromNextMonthStart),
            ),
          ],
          onChanged: (v) => from = v ?? from,
        ),
        Text(l10n.shareChangeHint),
      ],
      save: () => ref
          .read(teacherRepositoryProvider)
          .setShare(
            teacher.id,
            share.trim().isEmpty ? null : parsePercent(share),
            subjectId: subject,
            from: from,
          ),
    );
    if (saved != null) ref.invalidate(centerTeachingProvider);
  }

  Future<void> _change(
    BuildContext context,
    WidgetRef ref, {
    required String title,
    required String body,
    required Future<Result<void>> Function() run,
    String? conflict,
  }) async {
    final done = AppLocalizations.of(context).saved;
    final sure = await confirmAction(
      context,
      title: title,
      body: body,
      action: title,
    );
    if (!sure || !context.mounted) return;
    final result = await run();
    if (!context.mounted) return;
    if (reportResult(context, result, done, conflict: conflict)) _reload(ref);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final repo = ref.read(teacherRepositoryProvider);
    final teachers = loadedOrEmpty(ref.watch(centerTeachersProvider));
    final owner = isOwner(ref);
    final today = centerToday();
    final now = DateTime.now();
    return DataPage<CenterTeaching>(
      title: l10n.adminTeachers,
      value: ref.watch(centerTeachingProvider),
      onRefresh: () => _reload(ref),
      addLabel: l10n.inviteTeacher,
      onAdd: canDo(ref, StaffPermission.teachersInvite)
          ? () => _invite(context, ref, owner: owner)
          : null,
      builder: (context, data) {
        Widget teacher(TeacherOption t) {
          final share = shareOn([
            for (final a in data.agreements)
              if (a.teacherId == t.id) a,
          ], today);
          return ListTile(
            leading: PersonBadge(t.name),
            title: Text(t.name),
            subtitle: owner
                ? Text(
                    share == null
                        ? l10n.noShareYet
                        : l10n.shareLine(percentText(share)),
                  )
                : null,
            trailing: owner
                ? PopupMenuButton<VoidCallback>(
                    tooltip: l10n.accountActions(t.name),
                    onSelected: (run) => run(),
                    itemBuilder: (_) => [
                      PopupMenuItem(
                        value: () => _share(context, ref, t, share),
                        child: Text(l10n.editShare),
                      ),
                      PopupMenuItem(
                        value: () => _change(
                          context,
                          ref,
                          title: l10n.removeTeacher,
                          body: l10n.removeTeacherBody(t.name),
                          run: () => repo.removeTeacher(t.id),
                          conflict: l10n.teacherHasSubjects,
                        ),
                        child: Text(l10n.removeTeacher),
                      ),
                    ],
                  )
                : null,
          );
        }

        return [
          if (teachers.isEmpty) ListTile(title: Text(l10n.noCenterTeachers)),
          for (final t in teachers) teacher(t),
          if (data.invitations.isNotEmpty) SectionTitle(l10n.invitationsTitle),
          for (final i in data.invitations)
            ListTile(
              title: Text(i.teacherName),
              subtitle: Text(
                [
                  invitationStatusLabel(l10n, i, now),
                  if (i.shareBp case final share?)
                    l10n.shareLine(percentText(share)),
                ].join(' · '),
              ),
              trailing: i.isOpen(now)
                  ? IconButton(
                      tooltip: l10n.cancelInvitation,
                      icon: const Icon(Icons.close),
                      onPressed: () => _change(
                        context,
                        ref,
                        title: l10n.cancelInvitation,
                        body: l10n.cancelInvitationBody(i.teacherName),
                        run: () => repo.cancelInvitation(i.id),
                      ),
                    )
                  : null,
            ),
        ];
      },
    );
  }
}
