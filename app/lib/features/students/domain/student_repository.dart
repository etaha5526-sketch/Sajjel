import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/features/students/domain/student_import.dart';
import 'package:centers_app/features/students/domain/student_models.dart';

typedef RegisteredStudent = ({String id, StudentCard card});

/// What happened to one imported line: added, already there, or refused.
typedef ImportOutcome = ({int line, bool added, RowProblem? problem});

/// Students of the signed-in user's center, a teacher's own students, and a
/// student's own page.
abstract interface class StudentRepository {
  static const pageSize = 50;

  /// Rows sent in one call. The server takes at most 100.
  static const importChunk = 100;

  Future<Result<List<StudentRow>>> search({
    String text = '',
    String? subjectId,
    bool archived = false,
    StudentRow? after,
  });
  Future<Result<StudentDetails>> details(String id);

  /// The activation code comes back once.
  Future<Result<RegisteredStudent>> register(
    StudentInput student, {
    int? number,
    GuardianInput? guardian,
    ConsentMethod? whatsappConsent,
    List<SubjectChoice> subjects = const [],
  });
  Future<Result<void>> update(String id, StudentInput student);
  Future<Result<void>> archive(String id);
  Future<Result<void>> restore(String id);

  /// Enrolls, or moves to another group when already enrolled.
  Future<Result<void>> enroll(String id, SubjectChoice choice);
  Future<Result<void>> endEnrollment(String enrollmentId);

  Future<Result<void>> saveGuardian(
    String studentId,
    GuardianInput guardian, {
    String? id,
  });
  Future<Result<void>> removeGuardian(String id);
  Future<Result<void>> setConsent(
    String guardianId,
    ConsentChannel channel, {
    required bool granted,
    required ConsentMethod method,
  });

  /// One page of cards, at most [pageSize].
  Future<Result<List<StudentCard>>> cards(CardFilter filter, {int? after});

  /// The old QR stops working.
  Future<Result<void>> renewCard(String id);

  /// The student whose card was scanned, if this user may see him.
  Future<Result<StudentRow>> byCard(String code);

  /// Sending the same rows again adds nobody twice.
  Future<Result<List<ImportOutcome>>> import(
    List<ImportRow> rows, {
    SubjectChoice? into,
  });

  Future<Result<List<StudentRow>>> teacherStudents(
    String centerId, {
    String text = '',
    String? subjectId,
    StudentRow? after,
  });

  /// The kept answer at once, then the fresh one.
  Stream<Result<StudentHomeData>> myHome();
}
