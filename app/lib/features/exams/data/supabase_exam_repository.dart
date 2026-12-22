import 'package:centers_app/core/json.dart';
import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/core/supabase/supabase_gateway.dart';
import 'package:centers_app/features/exams/domain/exam_models.dart';
import 'package:centers_app/features/exams/domain/exam_repository.dart';

class SupabaseExamRepository implements ExamRepository {
  const new(this._gateway);

  final SupabaseGateway _gateway;

  @override
  Future<Result<List<ExamRow>>> exams(
    String centerId, {
    String? subjectId,
    ExamRow? after,
  }) => _gateway.rpc(
    'exam_list',
    params: {
      'p_center_id': centerId,
      'p_subject_id': subjectId,
      'p_before_date': after?.heldOn,
      'p_before_id': after?.id,
      'p_limit': ExamRepository.pageSize,
    },
    parse: (data) => jsonList(data, ExamRow.fromJson),
  );

  @override
  Future<Result<ExamSheet>> sheet(String examId) => _gateway.rpc(
    'exam_sheet',
    params: {'p_exam_id': examId},
    parse: (data) => ExamSheet.fromJson(data! as Json),
  );

  @override
  Future<Result<void>> save(String id, ExamInput exam) => _gateway.rpc(
    'save_exam',
    params: {
      'p_id': id,
      'p_subject_id': exam.subjectId,
      'p_title': exam.title,
      'p_max_score': exam.maxScore,
      'p_held_on': exam.heldOn,
      'p_group_id': exam.groupId,
    },
    parse: (_) {},
  );

  @override
  Future<Result<void>> delete(String examId) =>
      _gateway.rpc('delete_exam', params: {'p_exam_id': examId}, parse: (_) {});

  @override
  Future<Result<void>> publish(String examId) => _gateway.rpc(
    'publish_exam',
    params: {'p_exam_id': examId},
    parse: (_) {},
  );

  @override
  Future<Result<void>> saveGrades(
    String examId,
    List<GradeEntry> grades, {
    String? reason,
  }) => _gateway.rpc(
    'save_grades',
    params: {
      'p_exam_id': examId,
      'p_grades': [
        for (final g in grades)
          {
            'student_id': g.studentId,
            if (g.remove) 'remove': true else 'score': g.score,
          },
      ],
      'p_reason': reason,
    },
    parse: (_) {},
  );

  @override
  Future<Result<List<GradeChange>>> history(String examId, String studentId) =>
      _gateway.rpc(
        'grade_history',
        params: {'p_exam_id': examId, 'p_student_id': studentId},
        parse: (data) => jsonList(data, GradeChange.fromJson),
      );

  @override
  Future<Result<StudentExams>> student(String? studentId) => _gateway.rpc(
    'student_exams',
    params: {'p_student_id': studentId},
    parse: (data) => StudentExams.fromJson(data! as Json),
  );

  @override
  Future<Result<List<TeacherNote>>> notes(String? studentId) => _gateway.rpc(
    'student_notes',
    params: {'p_student_id': studentId},
    parse: (data) => jsonList(data, TeacherNote.fromJson),
  );

  @override
  Future<Result<void>> saveNote(String id, NoteInput note) => _gateway.rpc(
    'save_note',
    params: {
      'p_id': id,
      'p_student_id': note.studentId,
      'p_subject_id': note.subjectId,
      'p_body': note.body,
      'p_in_guardian_report': note.inGuardianReport,
      'p_visible_to_student': note.visibleToStudent,
    },
    parse: (_) {},
  );

  @override
  Future<Result<void>> deleteNote(String id) =>
      _gateway.rpc('delete_note', params: {'p_note_id': id}, parse: (_) {});

  @override
  Future<Result<GradesReport>> report(
    String centerId, {
    required String from,
    required String to,
    String? subjectId,
    String? teacherId,
  }) => _gateway.rpc(
    'grades_report',
    params: {
      'p_center_id': centerId,
      'p_from': from,
      'p_to': to,
      'p_subject_id': subjectId,
      'p_teacher_user_id': teacherId,
    },
    parse: (data) => GradesReport.fromJson(data! as Json),
  );
}
