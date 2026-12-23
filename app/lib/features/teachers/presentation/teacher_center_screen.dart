import 'package:centers_app/core/error/failure.dart';
import 'package:centers_app/core/money/percent.dart';
import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/core/theme/app_accents.dart';
import 'package:centers_app/core/widgets/actions.dart';
import 'package:centers_app/core/widgets/data_page.dart';
import 'package:centers_app/core/widgets/icon_badge.dart';
import 'package:centers_app/features/accounting/presentation/accounting_providers.dart';
import 'package:centers_app/features/attendance/presentation/attendance_providers.dart';
import 'package:centers_app/features/catalog/presentation/schedule_text.dart';
import 'package:centers_app/features/exams/presentation/exam_providers.dart';
import 'package:centers_app/features/students/presentation/student_providers.dart';
import 'package:centers_app/features/teachers/domain/teacher_models.dart';
import 'package:centers_app/features/teachers/presentation/teacher_providers.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

/// One of the teacher's centers: his share, subjects and weekly times. The
/// menu switches between his centers.
class TeacherCenterScreen extends ConsumerWidget {
  const new({required this.id, super.key});

  final String id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final overview = ref.watch(teacherOverviewProvider);
    final centers = switch (overview.value) {
      Ok(:final value) => value.centers,
      _ => const <TeacherCenter>[],
    };
    final center = centers.where((c) => c.id == id).firstOrNull;
    final today = centerToday();
    return DataPage<TeacherCenter>(
      title: center?.name ?? l10n.centerTitle,
      // He may have been removed from this center meanwhile.
      value: overview.whenData(
        (result) => switch (result) {
          Ok() => center == null ? const Err(NotFoundFailure()) : Ok(center),
          Err(:final failure) => Err(failure),
        },
      ),
      onRefresh: () => ref.invalidate(teacherOverviewProvider),
      actions: [
        if (centers.length > 1)
          PopupMenuButton<String>(
            tooltip: l10n.switchCenter,
            icon: const Icon(Icons.swap_horiz),
            initialValue: id,
            onSelected: (next) =>
                context.pushReplacement(TeacherRoutes.center(next)),
            itemBuilder: (_) => [
              for (final c in centers)
                PopupMenuItem(value: c.id, child: Text(c.name)),
            ],
          ),
      ],
      builder: (context, c) {
        String share(String? subjectId) =>
            switch (shareOn(c.agreements, today, subjectId: subjectId)) {
              final int bp => l10n.shareLine(percentText(bp)),
              null => l10n.noShareYet,
            };
        final upcoming = [
          for (final a in c.agreements)
            if (a.effectiveFrom.compareTo(today) > 0) a,
        ];
        return [
          ListTile(title: Text(share(null))),
          for (final a in upcoming)
            if (a.shareBp case final bp?)
              ListTile(
                leading: const Icon(Icons.update),
                title: Text(
                  l10n.shareUpcoming(percentText(bp), a.effectiveFrom),
                ),
                subtitle: switch (c.subjects
                    .where((s) => s.id == a.subjectId)
                    .firstOrNull) {
                  final s? => Text(s.title),
                  null => null,
                },
              ),
          if (c.subjects.isNotEmpty)
            ListTile(
              leading: const IconBadge(
                Icons.fact_check_rounded,
                AppAccent.green,
              ),
              title: Text(l10n.attendanceSection),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => context.push(AttendanceRoutes.day(id)),
            ),
          ListTile(
            leading: const IconBadge(Icons.quiz_rounded, AppAccent.violet),
            title: Text(l10n.examsSection),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push(ExamRoutes.center(id)),
          ),
          ListTile(
            leading: const IconBadge(Icons.groups_rounded, AppAccent.blue),
            title: Text(l10n.studentsTitle),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push(StudentRoutes.teacher(id)),
          ),
          ListTile(
            leading: const IconBadge(Icons.calculate_rounded, AppAccent.gold),
            title: Text(l10n.calcTitle),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push(AccountingRoutes.mineIn(id)),
          ),
          SectionTitle(l10n.subjectsTitle),
          if (c.subjects.isEmpty) ListTile(title: Text(l10n.noSubjects)),
          for (final s in c.subjects)
            ListTile(
              title: Text(s.title),
              subtitle: Text(
                [
                  share(s.id),
                  for (final slot in s.slots)
                    [
                      slotText(l10n, slot),
                      ?s.groupName(slot.groupId),
                    ].join(' · '),
                ].join('\n'),
              ),
            ),
        ];
      },
    );
  }
}
