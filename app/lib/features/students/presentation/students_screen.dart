import 'package:centers_app/core/widgets/icon_badge.dart';
import 'package:centers_app/core/widgets/paged_list.dart';
import 'package:centers_app/features/catalog/presentation/catalog_providers.dart';
import 'package:centers_app/features/centers/domain/center_models.dart';
import 'package:centers_app/features/centers/presentation/center_providers.dart';
import 'package:centers_app/features/students/domain/student_models.dart';
import 'package:centers_app/features/students/domain/student_repository.dart';
import 'package:centers_app/features/students/presentation/student_forms.dart';
import 'package:centers_app/features/students/presentation/student_providers.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

/// The center's students: search, filter by subject, add, scan, import.
class StudentsScreen extends ConsumerStatefulWidget {
  const new({super.key});

  @override
  ConsumerState<StudentsScreen> createState() => _StudentsScreenState();
}

class _StudentsScreenState extends ConsumerState<StudentsScreen> {
  var _list = GlobalKey<PagedListState<StudentRow>>();
  String _text = '';
  String? _subject;
  bool _archived = false;

  void _filter(VoidCallback change) => setState(() {
    change();
    _list = GlobalKey();
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final canWrite = canDo(ref, StaffPermission.studentsWrite);
    final subjects = loadedOrEmpty(ref.watch(subjectsProvider));
    ref.listen(
      studentsVersionProvider,
      (_, _) => _list.currentState?.refresh(),
    );
    return Scaffold(
      appBar: AppBar(
        title: Text(_archived ? l10n.archivedStudents : l10n.studentsTitle),
        actions: [
          IconButton(
            tooltip: l10n.scanCard,
            icon: const Icon(Icons.qr_code_scanner),
            onPressed: () => context.push(StudentRoutes.scan),
          ),
          if (canWrite)
            PopupMenuButton<VoidCallback>(
              onSelected: (run) => run(),
              itemBuilder: (_) => [
                PopupMenuItem(
                  value: () => context.push(StudentRoutes.cards),
                  child: Text(l10n.printCards),
                ),
                PopupMenuItem(
                  value: () => context.push(StudentRoutes.import),
                  child: Text(l10n.importStudents),
                ),
                if (isOwner(ref))
                  PopupMenuItem(
                    value: () => _filter(() => _archived = !_archived),
                    child: Text(
                      _archived ? l10n.currentStudents : l10n.archivedStudents,
                    ),
                  ),
              ],
            ),
        ],
      ),
      floatingActionButton: canWrite && !_archived
          ? FloatingActionButton.extended(
              onPressed: () => registerStudent(context, ref),
              icon: const Icon(Icons.person_add),
              label: Text(l10n.addStudent),
            )
          : null,
      body: SafeArea(
        child: Column(
          children: [
            SearchField(
              label: l10n.searchStudentsGuardian,
              onChanged: (text) => _filter(() => _text = text),
            ),
            if (subjects.isNotEmpty && !_archived)
              SubjectChips(
                subjects: [for (final s in subjects) (s.id, s.title)],
                selected: _subject,
                onChanged: (id) => _filter(() => _subject = id),
              ),
            Expanded(
              child: PagedList<StudentRow>(
                key: _list,
                pageSize: StudentRepository.pageSize,
                emptyMessage: l10n.noStudents,
                load: (after) => ref
                    .read(studentRepositoryProvider)
                    .search(
                      text: _text,
                      subjectId: _archived ? null : _subject,
                      archived: _archived,
                      after: after,
                    ),
                itemBuilder: (context, s) => StudentTile(
                  s,
                  onTap: () => context.push(StudentRoutes.student(s.id)),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// One row of a student list.
class StudentTile extends StatelessWidget {
  const new(this.student, {this.onTap, super.key});

  final StudentRow student;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => ListTile(
    leading: PersonBadge(student.name),
    title: Text(student.name),
    subtitle: Text(
      [
        '${student.number}',
        ?student.grade,
        if (!student.activated) AppLocalizations.of(context).notActivatedYet,
      ].join(' · '),
    ),
    trailing: onTap == null ? null : const Icon(Icons.chevron_right),
    onTap: onTap,
  );
}

/// Filters a list by one subject; tapping it again shows everyone.
class SubjectChips extends StatelessWidget {
  const new({
    required this.subjects,
    required this.selected,
    required this.onChanged,
    super.key,
  });

  final List<(String, String)> subjects;
  final String? selected;
  final ValueChanged<String?> onChanged;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    padding: const EdgeInsets.symmetric(horizontal: 16),
    child: Row(
      spacing: 8,
      children: [
        for (final (id, title) in subjects)
          FilterChip(
            label: Text(title),
            selected: selected == id,
            onSelected: (on) => onChanged(on ? id : null),
          ),
      ],
    ),
  );
}
