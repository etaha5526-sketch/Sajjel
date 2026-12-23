import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/core/security/platform_security.dart';
import 'package:centers_app/core/widgets/actions.dart';
import 'package:centers_app/core/widgets/data_page.dart';
import 'package:centers_app/features/attendance/presentation/attendance_providers.dart';
import 'package:centers_app/features/centers/domain/center_models.dart';
import 'package:centers_app/features/centers/presentation/center_providers.dart';
import 'package:centers_app/features/exams/presentation/exam_providers.dart';
import 'package:centers_app/features/guardians/presentation/message_providers.dart';
import 'package:centers_app/features/payments/presentation/payment_providers.dart';
import 'package:centers_app/features/students/domain/student_models.dart';
import 'package:centers_app/features/students/presentation/student_forms.dart';
import 'package:centers_app/features/students/presentation/student_providers.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

/// One student: his data, card, guardians and subjects.
class StudentScreen extends ConsumerWidget {
  const new({required this.id, super.key});

  final String id;

  Future<void> _card(
    BuildContext context,
    WidgetRef ref,
    StudentDetails s, {
    required bool share,
  }) async {
    final l10n = AppLocalizations.of(context);
    final needsCode =
        !s.activated &&
        switch (ref.read(centerAccessProvider).value) {
          Ok(:final value) => value.settings.requireActivationCode,
          _ => true,
        };
    if (needsCode) {
      final sure = await confirmAction(
        context,
        title: l10n.newCodeTitle,
        body: l10n.newCodeBody,
        action: l10n.continueAction,
      );
      if (!sure || !context.mounted) return;
    }
    final result = await ref
        .read(studentRepositoryProvider)
        .cards(CardFilter(from: s.number, to: s.number));
    if (!context.mounted) return;
    switch (result) {
      case Ok(value: [final card, ...]):
        // The new code must be seen even if printing is cancelled.
        if (card.activationCode != null) {
          await showNewCard(context, ref, card);
        } else {
          await outputCards(context, ref, [card], share: share);
        }
      case Ok():
        ref.invalidate(studentProvider(id));
      case Err():
        reportResult(context, result, '');
    }
  }

  Future<void> _confirmed(
    BuildContext context,
    WidgetRef ref, {
    required String title,
    required String body,
    required Future<Result<void>> Function() run,
  }) async {
    final l10n = AppLocalizations.of(context);
    final sure = await confirmAction(
      context,
      title: title,
      body: body,
      action: title,
    );
    if (!sure || !context.mounted) return;
    final result = await run();
    if (!context.mounted) return;
    if (reportResult(context, result, l10n.saved)) studentChanged(ref, id);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final repo = ref.read(studentRepositoryProvider);
    final value = ref.watch(studentProvider(id));
    final canWrite = canDo(ref, StaffPermission.studentsWrite);
    final owner = isOwner(ref);
    final loaded = switch (value.value) {
      Ok(:final value) => value,
      _ => null,
    };
    return SecureScreen(
      child: DataPage<StudentDetails>(
        title: l10n.studentTitle,
        value: value,
        onRefresh: () => ref.invalidate(studentProvider(id)),
        actions: [
          if (canWrite && loaded != null && !loaded.archived)
            PopupMenuButton<VoidCallback>(
              onSelected: (run) => run(),
              itemBuilder: (_) => [
                PopupMenuItem(
                  value: () => editStudent(context, ref, loaded),
                  child: Text(l10n.editStudent),
                ),
                PopupMenuItem(
                  value: () => _confirmed(
                    context,
                    ref,
                    title: l10n.renewCard,
                    body: l10n.renewCardBody,
                    run: () => repo.renewCard(id),
                  ),
                  child: Text(l10n.renewCard),
                ),
                PopupMenuItem(
                  value: () async {
                    await _confirmed(
                      context,
                      ref,
                      title: l10n.archiveStudent,
                      body: l10n.archiveStudentBody(loaded.name),
                      run: () async {
                        final result = await repo.archive(id);
                        if (result is Ok && !owner && context.mounted) {
                          // Staff cannot open an archived student.
                          studentChanged(ref);
                          context.pop();
                        }
                        return result;
                      },
                    );
                  },
                  child: Text(l10n.archiveStudent),
                ),
              ],
            ),
        ],
        builder: (context, s) {
          final write = canWrite && !s.archived;
          final guardians =
              write ||
              !s.archived && canDo(ref, StaffPermission.guardiansManage);
          return [
            ListTile(
              title: Text(
                s.name,
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              subtitle: s.archived
                  ? Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: StatusMark(l10n.archivedMark),
                    )
                  : s.activated
                  ? null
                  : Text(l10n.notActivatedYet),
            ),
            if (s.archived && owner)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: OutlinedButton(
                  onPressed: () => _confirmed(
                    context,
                    ref,
                    title: l10n.restoreStudent,
                    body: l10n.restoreStudentBody,
                    run: () => repo.restore(id),
                  ),
                  child: Text(l10n.restoreStudent),
                ),
              ),
            InfoTile(l10n.studentNumberLabel, '${s.number}', ltr: true),
            if (s.grade case final grade?) InfoTile(l10n.gradeLabel, grade),
            if (s.phone case final phone?)
              InfoTile(l10n.phoneLabel, phone, ltr: true),
            if (s.notes case final notes?)
              ListTile(title: Text(l10n.notesLabel), subtitle: Text(notes)),
            if (write)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton.icon(
                      onPressed: () => _card(context, ref, s, share: false),
                      icon: const Icon(Icons.print),
                      label: Text(l10n.printCard),
                    ),
                    OutlinedButton.icon(
                      onPressed: () => _card(context, ref, s, share: true),
                      icon: const Icon(Icons.share),
                      label: Text(l10n.shareCard),
                    ),
                  ],
                ),
              ),
            if (canDo(ref, StaffPermission.attendanceRecord) ||
                canDo(ref, StaffPermission.attendanceEdit) ||
                canDo(ref, StaffPermission.reportsView))
              ListTile(
                leading: const Icon(Icons.how_to_reg),
                title: Text(l10n.studentAttendance),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => context.push(AttendanceRoutes.student(id)),
              ),
            if (canReadExams(ref))
              ListTile(
                leading: const Icon(Icons.insights),
                title: Text(l10n.studentGrades),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => context.push(ExamRoutes.student(id)),
              ),
            if (canSeeAccount(ref)) _AccountTile(id),
            SectionTitle(l10n.subjectsTitle),
            if (s.enrollments.isEmpty)
              ListTile(title: Text(l10n.studentNoSubjects)),
            for (final e in s.enrollments)
              ListTile(
                title: Text(e.subject),
                subtitle: e.group == null ? null : Text(e.group!),
                onTap: write ? () => enrollStudent(context, ref, s, e) : null,
                trailing: write
                    ? IconButton(
                        tooltip: l10n.endEnrollment,
                        icon: const Icon(Icons.remove_circle_outline),
                        onPressed: () => _confirmed(
                          context,
                          ref,
                          title: l10n.endEnrollment,
                          body: l10n.endEnrollmentBody(s.name, e.subject),
                          run: () => repo.endEnrollment(e.id),
                        ),
                      )
                    : null,
              ),
            if (write)
              ListTile(
                leading: const Icon(Icons.add),
                title: Text(l10n.enrollTitle),
                onTap: () => enrollStudent(context, ref, s),
              ),
            SectionTitle(l10n.guardiansTitle),
            if (s.guardians.isEmpty) ListTile(title: Text(l10n.noGuardians)),
            for (final g in s.guardians)
              ListTile(
                title: Text(g.name),
                subtitle: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(g.phone, textDirection: TextDirection.ltr),
                    Text(
                      [
                        relationLabel(l10n, g.relation),
                        if (g.isPrimary) l10n.primaryGuardian,
                        if (g.whatsapp) l10n.whatsappYes else l10n.whatsappNo,
                        if (s.aiCalls)
                          if (g.aiCall) l10n.aiCallYes else l10n.aiCallNo,
                      ].join(' · '),
                    ),
                  ],
                ),
                trailing: guardians
                    ? PopupMenuButton<VoidCallback>(
                        tooltip: l10n.guardianActions(g.name),
                        onSelected: (run) => run(),
                        itemBuilder: (_) => [
                          PopupMenuItem(
                            value: () => editGuardian(context, ref, s, g),
                            child: Text(l10n.editGuardian),
                          ),
                          PopupMenuItem(
                            value: () => changeConsent(context, ref, s, g),
                            child: Text(
                              g.whatsapp
                                  ? l10n.stopWhatsapp
                                  : l10n.allowWhatsapp,
                            ),
                          ),
                          if (s.aiCalls)
                            PopupMenuItem(
                              value: () => changeConsent(
                                context,
                                ref,
                                s,
                                g,
                                ConsentChannel.aiCall,
                              ),
                              child: Text(
                                g.aiCall ? l10n.stopAiCall : l10n.allowAiCall,
                              ),
                            ),
                          PopupMenuItem(
                            value: () => _confirmed(
                              context,
                              ref,
                              title: l10n.removeGuardian,
                              body: l10n.removeGuardianBody(g.name),
                              run: () => repo.removeGuardian(g.id),
                            ),
                            child: Text(l10n.removeGuardian),
                          ),
                        ],
                      )
                    : null,
              ),
            if (!s.archived && canDo(ref, StaffPermission.guardiansManage))
              ListTile(
                leading: const Icon(Icons.visibility_outlined),
                title: Text(l10n.weeklyPreview),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => context.push(MessageRoutes.previewOf(id)),
              ),
            if (guardians)
              ListTile(
                leading: const Icon(Icons.add),
                title: Text(l10n.addGuardian),
                onTap: () => editGuardian(context, ref, s),
              ),
          ];
        },
      ),
    );
  }
}

/// Opens his account, and already says what he owes.
class _AccountTile extends ConsumerWidget {
  const new(this.id);

  final String id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final due = switch (ref.watch(accountProvider(id)).value) {
      Ok(:final value) => value.due,
      _ => null,
    };
    return ListTile(
      leading: const Icon(Icons.payments),
      title: Text(l10n.accountTitle),
      subtitle: due == null
          ? null
          : Text(
              due.isZero ? l10n.owesNothing : l10n.owes(l10n.money(due)),
              style: due.isZero
                  ? null
                  : TextStyle(color: Theme.of(context).colorScheme.error),
            ),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => context.push(PaymentRoutes.account(id)),
    );
  }
}
