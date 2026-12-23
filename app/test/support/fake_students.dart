import 'package:centers_app/core/error/failure.dart';
import 'package:centers_app/core/json.dart';
import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/features/students/domain/student_files.dart';
import 'package:centers_app/features/students/domain/student_import.dart';
import 'package:centers_app/features/students/domain/student_models.dart';
import 'package:centers_app/features/students/domain/student_repository.dart';
import 'package:material_ui/material_ui.dart';

/// Students, files and camera in memory. Records every change in [calls].
class FakeStudents implements StudentRepository {
  final calls = <String>[];
  Failure? failNext;
  List<StudentRow> rows = [
    for (var i = 0; i < 60; i++)
      StudentRow(
        id: 'st$i',
        number: 1001 + i,
        name: 'طالب ${1001 + i}',
        grade: 'تالتة ثانوي',
        activated: i.isEven,
      ),
  ];
  Json detail = {
    'id': 'st0',
    'student_number': 1001,
    'full_name': 'طالب 1001',
    'grade': 'تالتة ثانوي',
    'phone': '01000000001',
    'notes': 'بيقعد قدام',
    'activated': false,
    'archived': false,
    'guardians': [
      {
        'id': 'gu1',
        'full_name': 'والد الطالب',
        'phone': '01100000001',
        'relation': 'father',
        'is_primary': true,
        'whatsapp': false,
      },
    ],
    'enrollments': [
      {
        'id': 'en1',
        'subject_id': 'sub1',
        'subject': 'فيزياء',
        'grade': 'تالتة ثانوي',
        'group_id': 'g1',
        'group': 'مجموعة السبت',
      },
    ],
  };
  Json homeExtra = {};
  final files = FakeFiles();
  late ValueChanged<String> scan;

  Widget scanner(ValueChanged<String> onCode) {
    scan = onCode;
    return const SizedBox.expand();
  }

  Future<Result<T>> _change<T>(String call, T value) async {
    calls.add(call);
    final failure = failNext;
    failNext = null;
    return failure == null ? Ok(value) : Err(failure);
  }

  Result<List<StudentRow>> _page(String text, StudentRow? after) => Ok(
    rows
        .where((r) => r.number > (after?.number ?? 0))
        .where((r) => r.name.contains(text))
        .take(StudentRepository.pageSize)
        .toList(),
  );

  @override
  Future<Result<List<StudentRow>>> search({
    String text = '',
    String? subjectId,
    bool archived = false,
    StudentRow? after,
  }) async {
    calls.add('search $text $subjectId $archived ${after?.number}');
    return archived ? const Ok([]) : _page(text, after);
  }

  @override
  Future<Result<StudentDetails>> details(String id) async =>
      Ok(StudentDetails.fromJson(detail));

  @override
  Future<Result<RegisteredStudent>> register(
    StudentInput student, {
    int? number,
    GuardianInput? guardian,
    ConsentMethod? whatsappConsent,
    List<SubjectChoice> subjects = const [],
  }) => _change(
    'register $student $number $guardian ${whatsappConsent?.name} $subjects',
    (
      id: 'new',
      card: StudentCard(
        number: 1061,
        name: student.name,
        token: 'AAAAAAAAAAAAAAAA',
        activationCode: 'ABCD2345',
      ),
    ),
  );

  @override
  Future<Result<void>> update(String id, StudentInput student) =>
      _change('update $id $student', null);

  @override
  Future<Result<void>> archive(String id) => _change('archive $id', null);

  @override
  Future<Result<void>> restore(String id) => _change('restore $id', null);

  @override
  Future<Result<void>> enroll(String id, SubjectChoice choice) =>
      _change('enroll $id ${choice.subjectId} ${choice.groupId}', null);

  @override
  Future<Result<void>> endEnrollment(String enrollmentId) =>
      _change('end $enrollmentId', null);

  @override
  Future<Result<void>> saveGuardian(
    String studentId,
    GuardianInput guardian, {
    String? id,
  }) => _change('guardian $studentId $guardian $id', null);

  @override
  Future<Result<void>> removeGuardian(String id) =>
      _change('removeGuardian $id', null);

  @override
  Future<Result<void>> setConsent(
    String guardianId,
    ConsentChannel channel, {
    required bool granted,
    required ConsentMethod method,
  }) => _change(
    'consent $guardianId ${channel.wire} $granted ${method.name}',
    null,
  );

  @override
  Future<Result<List<StudentCard>>> cards(CardFilter filter, {int? after}) =>
      _change(
        'cards ${filter.from} ${filter.to} ${filter.newCodes} $after',
        [
          for (final r in rows)
            if (r.number > (after ?? 0) &&
                r.number >= (filter.from ?? 0) &&
                r.number <= (filter.to ?? 999999999))
              StudentCard(
                number: r.number,
                name: r.name,
                token: 'AAAAAAAAAAAAAAAA',
                activationCode: r.activated || !filter.newCodes
                    ? null
                    : 'WXYZ6789',
              ),
        ].take(StudentRepository.pageSize).toList(),
      );

  @override
  Future<Result<void>> renewCard(String id) => _change('renew $id', null);

  @override
  Future<Result<StudentRow>> byCard(String code) =>
      _change('scan $code', rows.first);

  @override
  Future<Result<List<ImportOutcome>>> import(
    List<ImportRow> rows, {
    SubjectChoice? into,
  }) => _change('import ${rows.length} ${into?.subjectId}', [
    for (final r in rows)
      (
        line: r.line,
        added: r.name != 'رقم متاخد',
        problem: r.name == 'رقم متاخد' ? RowProblem.numberTaken : null,
      ),
  ]);

  @override
  Future<Result<List<StudentRow>>> teacherStudents(
    String centerId, {
    String text = '',
    String? subjectId,
    StudentRow? after,
  }) async {
    calls.add('teacher $centerId $text $subjectId ${after?.number}');
    return _page(text, after);
  }

  @override
  Stream<Result<StudentHomeData>> myHome() => Stream.value(
    Ok(
      StudentHomeData.fromJson({
        ...homeExtra,
        'full_name': 'طالب 1001',
        'student_number': 1001,
        'grade': 'تالتة ثانوي',
        'qr_token': 'AAAAAAAAAAAAAAAA',
        'center_name': 'سنتر النور',
        'center_code': 'nour1',
        'subjects': [
          {
            'name': 'فيزياء',
            'grade': 'تالتة ثانوي',
            'teacher': 'أستاذ أحمد',
            'group': 'مجموعة السبت',
            'slots': [
              {
                'id': 'sl1',
                'group_id': 'g1',
                'weekday': 6,
                'starts_at': '16:00:00',
                'duration_minutes': 120,
              },
            ],
          },
        ],
      }),
    ),
  );
}

class FakeFiles implements StudentFiles {
  List<ImportRow>? file;
  Exception? error;
  final printed = <StudentCard>[];
  bool? shared;

  @override
  Future<void> cards(
    List<StudentCard> cards,
    CardTexts texts, {
    bool share = false,
  }) async {
    if (error case final e?) throw e;
    printed.addAll(cards);
    shared = share;
  }

  @override
  Future<List<ImportRow>?> pickStudents() async {
    if (error case final e?) throw e;
    return file;
  }
}
