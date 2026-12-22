import 'package:centers_app/core/widgets/actions.dart';
import 'package:centers_app/core/widgets/async_result_view.dart';
import 'package:centers_app/core/widgets/paged_list.dart';
import 'package:centers_app/features/admin/admin_router.dart';
import 'package:centers_app/features/admin/domain/admin_models.dart';
import 'package:centers_app/features/admin/domain/admin_repository.dart';
import 'package:centers_app/features/admin/presentation/admin_providers.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

class AdminStudentsScreen extends ConsumerStatefulWidget {
  const new({required this.centerId, super.key});

  final String centerId;

  @override
  ConsumerState<AdminStudentsScreen> createState() => _AdminStudentsState();
}

class _AdminStudentsState extends ConsumerState<AdminStudentsScreen> {
  String _search = '';

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(l10n.studentsTitle)),
      body: Column(
        children: [
          SearchField(
            label: l10n.searchStudents,
            onChanged: (text) => setState(() => _search = text),
          ),
          Expanded(
            child: PagedList<StudentRow>(
              key: ValueKey(_search),
              pageSize: AdminRepository.pageSize,
              emptyMessage: l10n.noStudents,
              load: (after) => ref
                  .read(adminRepositoryProvider)
                  .students(widget.centerId, search: _search, after: after),
              itemBuilder: (context, s) => ListTile(
                title: Text(s.name),
                subtitle: Text([s.number, ?s.grade].join(' · ')),
                trailing: s.disabled
                    ? StatusMark(l10n.disabled)
                    : const Icon(Icons.chevron_right),
                onTap: () => context.push(AdminRoutes.student(s.id)),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// One student: read-only, plus the account actions only the admin has.
class AdminStudentScreen extends ConsumerWidget {
  const new({required this.studentId, super.key});

  final String studentId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final value = ref.watch(studentProvider(studentId));
    void reload() => ref.invalidate(studentProvider(studentId));
    return Scaffold(
      appBar: AppBar(title: Text(l10n.studentTitle)),
      body: AsyncResultView(
        value: value,
        onRetry: reload,
        builder: (context, s) => _Student(s, reload: reload),
      ),
    );
  }
}

class _Student extends ConsumerWidget {
  const new(this.s, {required this.reload});

  final StudentDetails s;
  final VoidCallback reload;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context).languageCode;
    final userId = s.userId;
    String attendance(String status) => switch (status) {
      'present' => l10n.attendancePresent,
      'absent' => l10n.attendanceAbsent,
      'excused' => l10n.attendanceExcused,
      _ => l10n.attendanceVoid,
    };
    String payment(String kind) => switch (kind) {
      'void' => l10n.paymentVoid,
      'refund' => l10n.paymentRefund,
      _ => l10n.paymentReceived,
    };
    return ListView(
      padding: const EdgeInsets.only(bottom: 32),
      children: [
        ListTile(
          title: Text(s.name, style: Theme.of(context).textTheme.headlineSmall),
          subtitle: s.disabled
              ? Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: StatusMark(l10n.disabled),
                )
              : null,
          trailing: userId == null
              ? null
              : AccountActions(
                  reset: () =>
                      ref.read(adminRepositoryProvider).resetPassword(userId),
                  setDisabled: ({required disabled}) => ref
                      .read(adminRepositoryProvider)
                      .setAccountDisabled(userId, disabled: disabled),
                  name: s.name,
                  login: '${s.number}',
                  disabled: s.disabled,
                  onChanged: reload,
                ),
        ),
        if (userId == null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text(l10n.studentNotActivated),
          ),
        InfoTile(l10n.studentNumberLabel, '${s.number}', ltr: true),
        if (s.grade case final grade?) InfoTile(l10n.gradeLabel, grade),
        if (s.phone case final phone?)
          InfoTile(l10n.phoneLabel, phone, ltr: true),
        InfoTile(l10n.dueLabel, s.due.format(locale: locale)),
        SectionTitle(l10n.guardiansTitle),
        if (s.guardians.isEmpty) const EmptyView(),
        for (final g in s.guardians) InfoTile(g.name, g.phone, ltr: true),
        SectionTitle(l10n.subjectsTitle),
        if (s.subjects.isEmpty) const EmptyView(),
        for (final x in s.subjects)
          ListTile(
            title: Text(x.name),
            subtitle: x.teacher == null ? null : Text(x.teacher!),
          ),
        SectionTitle(l10n.paymentsTitle),
        if (s.payments.isEmpty) const EmptyView(),
        for (final p in s.payments)
          ListTile(
            title: Text(p.amount.format(locale: locale)),
            subtitle: Text('${payment(p.kind)} · ${p.receipt} · ${p.date}'),
          ),
        SectionTitle(l10n.attendanceTitle),
        if (s.attendance.isEmpty) const EmptyView(),
        for (final a in s.attendance)
          ListTile(
            title: Text('${attendance(a.status)} · ${a.subject}'),
            subtitle: Text(a.date),
          ),
        SectionTitle(l10n.examsTitle),
        if (s.exams.isEmpty) const EmptyView(),
        for (final e in s.exams)
          ListTile(
            title: Text(e.title),
            subtitle: Text(e.date),
            trailing: Text(
              e.score == null ? l10n.examMissed : '${e.score} / ${e.maxScore}',
              textDirection: e.score == null ? null : TextDirection.ltr,
            ),
          ),
      ],
    );
  }
}
