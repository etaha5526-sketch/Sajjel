import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/features/exams/domain/exam_models.dart';

/// The server decides who may do what: only the teacher of the subject makes
/// exams, enters grades and writes notes; the center reads.
abstract interface class ExamRepository {
  static const pageSize = 30;

  /// The server takes this many grades at once.
  static const batchSize = 100;

  Future<Result<List<ExamRow>>> exams(
    String centerId, {
    String? subjectId,
    ExamRow? after,
  });
  Future<Result<ExamSheet>> sheet(String examId);

  /// The app makes the [id], so sending it again never makes a second exam.
  Future<Result<void>> save(String id, ExamInput exam);
  Future<Result<void>> delete(String examId);
  Future<Result<void>> publish(String examId);

  /// All or nothing, and safe to send again. A published grade changes only
  /// with a [reason].
  Future<Result<void>> saveGrades(
    String examId,
    List<GradeEntry> grades, {
    String? reason,
  });
  Future<Result<List<GradeChange>>> history(String examId, String studentId);

  /// Null is the signed-in student.
  Future<Result<StudentExams>> student(String? studentId);
  Future<Result<List<TeacherNote>>> notes(String? studentId);
  Future<Result<void>> saveNote(String id, NoteInput note);
  Future<Result<void>> deleteNote(String id);

  Future<Result<GradesReport>> report(
    String centerId, {
    required String from,
    required String to,
    String? subjectId,
    String? teacherId,
  });
}
