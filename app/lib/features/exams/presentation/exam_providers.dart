import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/features/centers/domain/center_models.dart';
import 'package:centers_app/features/centers/presentation/center_providers.dart';
import 'package:centers_app/features/exams/domain/exam_models.dart';
import 'package:centers_app/features/exams/domain/exam_repository.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show FutureProviderFamily;

abstract final class ExamRoutes {
  static String center(String centerId) => '/exams/center/$centerId';
  static String report(String centerId) => '${center(centerId)}/report';
  static String exam(String id) => '/exams/exam/$id';
  static String student(String id) => '/exams/student/$id';
  static const mine = '/exams/mine';
}

/// Overridden in `main_public.dart`, and in tests with a fake.
final examRepositoryProvider = Provider<ExamRepository>(
  (ref) => throw UnimplementedError('Overridden in main_public'),
);

/// Goes up after every change, so whatever shows exams loads again.
final examsVersionProvider = NotifierProvider<ExamsVersion, int>(
  ExamsVersion.new,
);

class ExamsVersion extends Notifier<int> {
  @override
  int build() => 0;

  void bump() => state++;
}

final FutureProviderFamily<Result<ExamSheet>, String> examSheetProvider =
    FutureProvider.autoDispose.family(
      (ref, id) => ref.watch(examRepositoryProvider).sheet(id),
    );

/// Null is the signed-in student.
final FutureProviderFamily<Result<StudentExams>, String?> studentExamsProvider =
    FutureProvider.autoDispose.family((ref, id) {
      ref.watch(examsVersionProvider);
      return ref.watch(examRepositoryProvider).student(id);
    });

final FutureProviderFamily<Result<List<TeacherNote>>, String?>
studentNotesProvider = FutureProvider.autoDispose.family(
  (ref, id) => ref.watch(examRepositoryProvider).notes(id),
);

typedef GradesQuery = ({
  String centerId,
  String from,
  String to,
  String? subjectId,
  String? teacherId,
});

final FutureProviderFamily<Result<GradesReport>, GradesQuery>
gradesReportProvider = FutureProvider.autoDispose.family((ref, q) {
  ref.watch(examsVersionProvider);
  return ref
      .watch(examRepositoryProvider)
      .report(
        q.centerId,
        from: q.from,
        to: q.to,
        subjectId: q.subjectId,
        teacherId: q.teacherId,
      );
});

/// The owner, and staff who read exams.
bool canReadExams(WidgetRef ref) =>
    canDo(ref, StaffPermission.examsManage) ||
    canDo(ref, StaffPermission.reportsView);

String gradePercent(num percent) =>
    '${scoreText((percent * 10).round() / 10)}%';

String rankText(AppLocalizations l10n, Rank r) =>
    r.tied ? l10n.rankTied('${r.rank}') : l10n.rankLine('${r.rank}');
