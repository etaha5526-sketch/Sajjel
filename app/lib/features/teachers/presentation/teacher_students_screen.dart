import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/core/widgets/paged_list.dart';
import 'package:centers_app/features/exams/presentation/exam_providers.dart';
import 'package:centers_app/features/students/domain/student_models.dart';
import 'package:centers_app/features/students/domain/student_repository.dart';
import 'package:centers_app/features/students/presentation/student_providers.dart';
import 'package:centers_app/features/students/presentation/students_screen.dart';
import 'package:centers_app/features/teachers/presentation/teacher_providers.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

/// The students of a teacher's own subjects in one center: name, number and
/// grade only.
class TeacherStudentsScreen extends ConsumerStatefulWidget {
  const new({required this.centerId, super.key});

  final String centerId;

  @override
  ConsumerState<TeacherStudentsScreen> createState() => _TeacherStudentsState();
}

class _TeacherStudentsState extends ConsumerState<TeacherStudentsScreen> {
  String _text = '';
  String? _subject;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final subjects = switch (ref.watch(teacherOverviewProvider).value) {
      Ok(:final value) => [
        for (final c in value.centers)
          if (c.id == widget.centerId)
            for (final s in c.subjects) (s.id, s.title),
      ],
      _ => const <(String, String)>[],
    };
    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.studentsTitle),
        actions: [
          IconButton(
            tooltip: l10n.scanCard,
            icon: const Icon(Icons.qr_code_scanner),
            onPressed: () => context.push(StudentRoutes.teacherScan),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            SearchField(
              label: l10n.searchNameOrNumber,
              onChanged: (text) => setState(() => _text = text),
            ),
            if (subjects.length > 1)
              SubjectChips(
                subjects: subjects,
                selected: _subject,
                onChanged: (id) => setState(() => _subject = id),
              ),
            Expanded(
              child: PagedList<StudentRow>(
                key: ValueKey((_text, _subject)),
                pageSize: StudentRepository.pageSize,
                emptyMessage: l10n.noStudents,
                load: (after) => ref
                    .read(studentRepositoryProvider)
                    .teacherStudents(
                      widget.centerId,
                      text: _text,
                      subjectId: _subject,
                      after: after,
                    ),
                itemBuilder: (context, s) => StudentTile(
                  s,
                  onTap: () => context.push(ExamRoutes.student(s.id)),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
