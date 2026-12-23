import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/core/theme/app_accents.dart';
import 'package:centers_app/core/widgets/data_page.dart';
import 'package:centers_app/core/widgets/form_dialog.dart';
import 'package:centers_app/core/widgets/icon_badge.dart';
import 'package:centers_app/features/catalog/domain/catalog_models.dart';
import 'package:centers_app/features/catalog/presentation/catalog_providers.dart';
import 'package:centers_app/features/centers/domain/center_models.dart';
import 'package:centers_app/features/centers/presentation/center_providers.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

String? teacherName(List<TeacherOption> teachers, String? id) {
  for (final t in teachers) {
    if (t.id == id) return t.name;
  }
  return null;
}

/// Creates or edits a subject; returns its id when saved.
Future<String?> editSubject(
  BuildContext context,
  WidgetRef ref, [
  Subject? subject,
]) async {
  final l10n = AppLocalizations.of(context);
  final repo = ref.read(catalogRepositoryProvider);
  // Never open with a half-loaded list: saving would drop the teacher.
  final loaded = await ref.read(centerTeachersProvider.future);
  if (!context.mounted) return null;
  final teachers = switch (loaded) {
    Ok(:final value) => value,
    Err() => null,
  };
  var name = subject?.name ?? '';
  var grade = subject?.grade ?? '';
  var teacher = subject?.teacherId;
  final saved = await showFormDialog<String>(
    context,
    title: subject == null ? l10n.addSubject : l10n.editSubject,
    conflict: l10n.subjectExists,
    fields: (_) => [
      FormInput(
        label: l10n.subjectNameLabel,
        initial: name,
        validator: FormRules.length(l10n),
        onChanged: (v) => name = v,
      ),
      FormInput(
        label: l10n.gradeOptional,
        initial: grade,
        onChanged: (v) => grade = v,
      ),
      if (teachers == null)
        Text(l10n.teachersNotLoaded)
      else
        DropdownButtonFormField<String?>(
          initialValue: teachers.any((t) => t.id == teacher) ? teacher : null,
          isExpanded: true,
          decoration: InputDecoration(labelText: l10n.roleTeacher),
          items: [
            DropdownMenuItem(child: Text(l10n.noTeacherYet)),
            for (final t in teachers)
              DropdownMenuItem(value: t.id, child: Text(t.name)),
          ],
          onChanged: (v) => teacher = v,
        ),
    ],
    save: () => repo.saveSubject(
      name: name.trim(),
      grade: grade.trim().isEmpty ? null : grade.trim(),
      teacherId: teacher,
      id: subject?.id,
    ),
  );
  if (saved != null) ref.invalidate(subjectsProvider);
  return saved?.value;
}

class SubjectsScreen extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final teachers = loadedOrEmpty(ref.watch(centerTeachersProvider));
    return DataPage<List<Subject>>(
      title: l10n.subjectsTitle,
      value: ref.watch(subjectsProvider),
      onRefresh: () => ref
        ..invalidate(subjectsProvider)
        ..invalidate(centerTeachersProvider),
      isEmpty: (subjects) => subjects.isEmpty,
      emptyMessage: l10n.noSubjects,
      addLabel: l10n.addSubject,
      onAdd: canDo(ref, StaffPermission.catalogManage)
          ? () async {
              final id = await editSubject(context, ref);
              if (id == null || !context.mounted) return;
              await context.push(CenterRoutes.subject(id));
            }
          : null,
      builder: (context, subjects) => [
        for (final s in subjects)
          ListTile(
            leading: const IconBadge(Icons.menu_book_rounded, AppAccent.blue),
            title: Text(s.title),
            subtitle: Text(
              [
                ?teacherName(teachers, s.teacherId),
                if (s.teacherId == null) l10n.noTeacherYet,
                if (s.prices.isEmpty) l10n.noPricesYet,
              ].join(' · '),
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push(CenterRoutes.subject(s.id)),
          ),
      ],
    );
  }
}
