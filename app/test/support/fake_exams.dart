import 'package:centers_app/core/error/failure.dart';
import 'package:centers_app/core/json.dart';
import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/features/exams/domain/exam_models.dart';
import 'package:centers_app/features/exams/domain/exam_repository.dart';

/// Exams in memory. Records every call in [calls]. Like the server, it sends a
/// student nothing about the others.
class FakeExams implements ExamRepository {
  final calls = <String>[];

  /// Answers the next change with this.
  Failure? failNext;

  /// Refuses the grades of this student, and with them the whole batch.
  String? refusedStudent;
  bool canEdit = true;
  bool canGrade = true;
  bool published = false;
  List<SubjectName> noteSubjects = [(id: 'sub1', title: 'فيزياء')];
  List<Json> students = [
    for (var i = 0; i < 60; i++)
      {
        'student_id': 'st$i',
        'student_number': 1001 + i,
        'full_name': 'طالب ${1001 + i}',
        if (i < 3) ...{'entered': true, 'score': i == 0 ? 15 : 18.5},
        if (i == 2) 'changed': true,
      },
  ];
  List<Json> noteRows = [
    {
      'id': 'n1',
      'subject_id': 'sub1',
      'subject': 'فيزياء',
      'teacher': 'أ. سامي',
      'body': 'محتاج يراجع الباب التاني',
      'created_at': '2026-12-20T10:00:00Z',
      'in_guardian_report': true,
      'visible_to_student': false,
      'mine': true,
    },
  ];
  List<Json> history_ = [
    {
      'changed_at': '2026-12-20T10:00:00Z',
      'old_score': 12,
      'new_score': 18.5,
      'removed': false,
      'reason': 'خطأ في الجمع',
      'changed_by': 'أ. سامي',
    },
  ];

  static Json exam(int i, {num? score = 15, String subject = 'sub1'}) => {
    'id': 'e$i',
    'subject_id': subject,
    'subject': subject == 'sub1' ? 'فيزياء' : 'كيمياء',
    'title': 'امتحان $i',
    'held_on': '2026-12-${10 + i}',
    'max_score': 20,
    'score': score,
    'published': i != 4,
    'rank': score == null ? null : 3,
    'tied': i == 3,
    'average': 13.25,
  };
  List<Json> studentRows = [
    exam(4, score: 18),
    exam(3),
    exam(5, score: 10, subject: 'sub2'),
    exam(2, score: null),
    exam(1, score: 8.5),
  ];

  Future<Result<T>> _change<T>(String call, T Function() value) async {
    calls.add(call);
    final failure = failNext;
    failNext = null;
    return failure == null ? Ok(value()) : Err(failure);
  }

  @override
  Future<Result<List<ExamRow>>> exams(
    String centerId, {
    String? subjectId,
    ExamRow? after,
  }) async {
    calls.add('exams $centerId $subjectId ${after?.id}');
    return Ok([
      for (var i = after == null ? 1 : 31; i <= (after == null ? 30 : 33); i++)
        ExamRow.fromJson({
          'id': 'e$i',
          'subject': 'فيزياء · تالتة ثانوي',
          'group_name': i == 1 ? 'مجموعة السبت' : null,
          'title': 'امتحان $i',
          'max_score': 20,
          'held_on': '2026-12-20',
          'published': i != 1,
          'graded': i == 2 ? 0 : 3,
          'average': i == 2 ? null : 17.33,
        }),
    ]);
  }

  @override
  Future<Result<ExamSheet>> sheet(String examId) async {
    calls.add('sheet $examId');
    return Ok(
      ExamSheet.fromJson({
        'id': examId,
        'subject_id': 'sub1',
        'subject': 'فيزياء · تالتة ثانوي',
        'group_id': null,
        'group_name': null,
        'teacher': 'أ. سامي',
        'title': 'امتحان الباب الأول',
        'max_score': 20,
        'held_on': '2026-12-20',
        'published': published,
        'can_grade': canGrade && canEdit,
        'can_edit': canEdit,
        'students': students,
      }),
    );
  }

  @override
  Future<Result<void>> save(String id, ExamInput e) => _change(
    'save ${e.subjectId} ${e.groupId} ${e.title} ${e.maxScore} ${e.heldOn}',
    () {},
  );

  @override
  Future<Result<void>> delete(String examId) =>
      _change('delete $examId', () {});

  @override
  Future<Result<void>> publish(String examId) =>
      _change('publish $examId', () => published = true);

  @override
  Future<Result<void>> saveGrades(
    String examId,
    List<GradeEntry> grades, {
    String? reason,
  }) {
    if (grades.any((g) => g.studentId == refusedStudent)) {
      calls.add('refused ${grades.length}');
      return Future.syncValue(const Err(NotFoundFailure()));
    }
    final text = [
      for (final g in grades)
        '${g.studentId}=${g.remove ? 'x' : g.score ?? 'absent'}',
    ].join(',');
    return _change('grades $text $reason', () {
      students = [
        for (final s in students)
          switch (grades.where((g) => g.studentId == s['student_id'])) {
            final match when match.isEmpty => s,
            final match => {
              ...s,
              'entered': !match.first.remove,
              'score': match.first.score,
            },
          },
      ];
    });
  }

  @override
  Future<Result<List<GradeChange>>> history(String examId, String studentId) =>
      _change(
        'history $studentId',
        () => [for (final h in history_) GradeChange.fromJson(h)],
      );

  @override
  Future<Result<StudentExams>> student(String? studentId) async {
    calls.add('student $studentId');
    return Ok(
      StudentExams.fromJson({
        'student_number': 1001,
        'full_name': 'طالب 1001',
        'note_subjects': [
          if (studentId != null)
            for (final s in noteSubjects) {'id': s.id, 'title': s.title},
        ],
        'exams': [
          for (final e in studentRows)
            if (studentId != null)
              e
            else if (e['published']! as bool)
              {...e}..remove('average'),
        ],
      }),
    );
  }

  @override
  Future<Result<List<TeacherNote>>> notes(String? studentId) async {
    calls.add('notes $studentId');
    return Ok([for (final n in noteRows) TeacherNote.fromJson(n)]);
  }

  @override
  Future<Result<void>> saveNote(String id, NoteInput n) => _change(
    'note ${n.studentId} ${n.subjectId} ${n.body} '
    'student:${n.visibleToStudent} guardian:${n.inGuardianReport}',
    () {},
  );

  @override
  Future<Result<void>> deleteNote(String id) =>
      _change('deleteNote $id', () => noteRows = []);

  @override
  Future<Result<GradesReport>> report(
    String centerId, {
    required String from,
    required String to,
    String? subjectId,
    String? teacherId,
  }) async {
    calls.add('report $centerId $from $to $subjectId $teacherId');
    return Ok(
      GradesReport.fromJson({
        'average': 72.5,
        'students_count': 501,
        'exams': [
          {
            'id': 'e1',
            'title': 'امتحان 1',
            'subject': 'فيزياء',
            'held_on': '2026-12-20',
            'graded': 3,
            'missed': 1,
            'average': 72.5,
            'best': 95,
            'worst': 40.5,
          },
        ],
        'students': [
          for (var i = 0; i < 40; i++)
            {
              'student_id': 'st$i',
              'student_number': 1001 + i,
              'full_name': 'طالب ${1001 + i}',
              'graded': 2,
              'missed': 1,
              'average': i == 39 ? null : 95 - i,
            },
        ],
      }),
    );
  }
}
