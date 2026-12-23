import 'package:centers_app/core/error/failure.dart';
import 'package:centers_app/core/json.dart';
import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/core/supabase/supabase_gateway.dart';
import 'package:centers_app/features/students/domain/student_import.dart';
import 'package:centers_app/features/students/domain/student_models.dart';
import 'package:centers_app/features/students/domain/student_repository.dart';

/// Every call is a database function: the center comes from the session, and
/// permissions are checked there.
class SupabaseStudentRepository implements StudentRepository {
  const new(this._gateway);

  final SupabaseGateway _gateway;

  Future<Result<void>> _run(String fn, Json params) =>
      _gateway.rpc(fn, params: params, parse: (_) {});

  @override
  Future<Result<List<StudentRow>>> search({
    String text = '',
    String? subjectId,
    bool archived = false,
    StudentRow? after,
  }) => _gateway.rpc(
    'search_students',
    params: {
      'p_search': text,
      'p_subject_id': subjectId,
      'p_archived': archived,
      'p_after_number': after?.number,
      'p_limit': StudentRepository.pageSize,
    },
    parse: (data) => jsonList(data, StudentRow.fromJson),
  );

  @override
  Future<Result<StudentDetails>> details(String id) => _gateway.rpc(
    'student_details',
    params: {'p_student_id': id},
    parse: (data) => StudentDetails.fromJson(data! as Json),
  );

  static Json _student(StudentInput s) => {
    'p_full_name': s.name,
    'p_grade': s.grade,
    'p_phone': s.phone,
    'p_notes': s.notes,
  };

  @override
  Future<Result<RegisteredStudent>> register(
    StudentInput student, {
    int? number,
    GuardianInput? guardian,
    ConsentMethod? whatsappConsent,
    List<SubjectChoice> subjects = const [],
  }) => _gateway.rpc(
    'register_student',
    params: {
      ..._student(student),
      'p_student_number': number,
      if (guardian != null) ...{
        'p_guardian_name': guardian.name,
        'p_guardian_phone': guardian.phone,
        'p_guardian_relation': guardian.relation.name,
        'p_whatsapp_consent': whatsappConsent?.wire,
      },
      'p_enrollments': [
        for (final s in subjects)
          {'subject_id': s.subjectId, 'group_id': s.groupId},
      ],
    },
    parse: (data) {
      final row = (data! as List).single as Json;
      return (
        id: row['student_id']! as String,
        card: StudentCard(
          number: row['student_number']! as int,
          name: student.name,
          grade: student.grade,
          token: row['qr_token']! as String,
          activationCode: row['activation_code'] as String?,
        ),
      );
    },
  );

  @override
  Future<Result<void>> update(String id, StudentInput student) =>
      _run('update_student', {'p_student_id': id, ..._student(student)});

  @override
  Future<Result<void>> archive(String id) =>
      _run('archive_student', {'p_student_id': id});

  @override
  Future<Result<void>> restore(String id) =>
      _run('restore_student', {'p_student_id': id});

  @override
  Future<Result<void>> enroll(String id, SubjectChoice choice) =>
      _run('enroll_student', {
        'p_student_id': id,
        'p_subject_id': choice.subjectId,
        'p_group_id': choice.groupId,
      });

  @override
  Future<Result<void>> endEnrollment(String enrollmentId) =>
      _run('end_enrollment', {'p_enrollment_id': enrollmentId});

  @override
  Future<Result<void>> saveGuardian(
    String studentId,
    GuardianInput guardian, {
    String? id,
  }) => _run('save_guardian_contact', {
    'p_student_id': studentId,
    'p_full_name': guardian.name,
    'p_phone': guardian.phone,
    'p_relation': guardian.relation.name,
    'p_is_primary': guardian.isPrimary,
    'p_contact_id': id,
  });

  @override
  Future<Result<void>> removeGuardian(String id) =>
      _run('remove_guardian_contact', {'p_contact_id': id});

  @override
  Future<Result<void>> setConsent(
    String guardianId,
    ConsentChannel channel, {
    required bool granted,
    required ConsentMethod method,
  }) => _run('record_guardian_consent', {
    'p_contact_id': guardianId,
    'p_channel': channel.wire,
    'p_granted': granted,
    'p_method': method.wire,
  });

  @override
  Future<Result<List<StudentCard>>> cards(CardFilter filter, {int? after}) =>
      _gateway.rpc(
        'student_cards',
        params: {
          'p_from': filter.from,
          'p_to': filter.to,
          'p_subject_id': filter.subjectId,
          'p_not_activated_only': filter.notActivatedOnly,
          'p_new_codes': filter.newCodes,
          'p_after_number': after,
          'p_limit': StudentRepository.pageSize,
        },
        parse: (data) => jsonList(data, StudentCard.fromJson),
      );

  @override
  Future<Result<void>> renewCard(String id) =>
      _run('renew_student_card', {'p_student_id': id});

  @override
  Future<Result<StudentRow>> byCard(String code) async {
    final found = await _gateway.rpc(
      'student_by_card',
      params: {'p_code': code},
      parse: (data) => jsonList(data, StudentRow.fromJson),
    );
    return switch (found) {
      Ok(value: [final row, ...]) => Ok(row),
      Ok() => const Err(NotFoundFailure()),
      Err(:final failure) => Err(failure),
    };
  }

  @override
  Future<Result<List<ImportOutcome>>> import(
    List<ImportRow> rows, {
    SubjectChoice? into,
  }) => _gateway.rpc(
    'import_students',
    params: {
      'p_rows': [for (final r in rows) r.data],
      'p_subject_id': into?.subjectId,
      'p_group_id': into?.groupId,
    },
    parse: (data) => jsonList(data, (j) {
      final result = j['result']! as String;
      final known = result == 'added' || result == 'exists';
      return (
        line: j['line']! as int,
        added: result == 'added',
        problem: known
            ? null
            : RowProblem.values.firstWhere(
                (p) => p.wire == result,
                orElse: () => RowProblem.name,
              ),
      );
    }),
  );

  @override
  Future<Result<List<StudentRow>>> teacherStudents(
    String centerId, {
    String text = '',
    String? subjectId,
    StudentRow? after,
  }) => _gateway.rpc(
    'my_teaching_students',
    params: {
      'p_center_id': centerId,
      'p_subject_id': subjectId,
      'p_after_number': after?.number ?? 0,
      'p_limit': StudentRepository.pageSize,
      'p_search': text,
    },
    parse: (data) => jsonList(data, StudentRow.fromJson),
  );

  @override
  Stream<Result<StudentHomeData>> myHome() => _gateway.live(
    'student-home',
    () => _gateway.client.rpc<Json>('my_student_home'),
    StudentHomeData.fromJson,
  );
}
