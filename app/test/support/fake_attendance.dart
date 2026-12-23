import 'package:centers_app/core/error/failure.dart';
import 'package:centers_app/core/export/table_export.dart';
import 'package:centers_app/core/json.dart';
import 'package:centers_app/core/money/money.dart';
import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/core/time/center_time.dart';
import 'package:centers_app/features/attendance/domain/attendance_models.dart';
import 'package:centers_app/features/attendance/domain/attendance_repository.dart';
import 'package:centers_app/features/teachers/presentation/teacher_providers.dart';

/// Attendance and exported files in memory. Records every change in [calls]
/// and the event ids in [events].
class FakeAttendance implements AttendanceRepository, TableExport {
  final calls = <String>[];
  final events = <String>[];
  final exported = <(ExportTable, ExportFormat)>[];
  Failure? failNext;

  /// Answers of the next calls to [record]; then "recorded".
  final answers = <Json>[];
  String status = 'scheduled';
  bool canRecord = true;
  bool canEdit = true;
  bool empty = false;

  static const Json row = {
    'student_id': 'st0',
    'student_number': 1001,
    'full_name': 'طالب 1001',
    'grade': 'تالتة ثانوي',
  };

  Json session(String id, {String? date, String? status}) {
    final day = date ?? centerToday();
    // Midnight at the center: already started at any hour the tests run.
    final d = DateTime.parse(day);
    final starts = CenterTime().instant(d.year, d.month, d.day);
    return {
      'session_id': id,
      'subject_id': 'sub1',
      'subject': 'فيزياء',
      'grade': 'تالتة ثانوي',
      'group_id': 'g1',
      'group_name': 'مجموعة السبت',
      'teacher': 'أستاذ أحمد',
      'starts_at': starts.toIso8601String(),
      'ends_at': starts.add(const Duration(hours: 2)).toIso8601String(),
      'business_date': day,
      'status': status ?? this.status,
      'expected': 3,
      'present': 1,
      'absent': 0,
      'can_record': canRecord,
      'can_edit': canEdit,
    };
  }

  List<Json> students = [
    {
      ...row,
      'expected': true,
      'status': 'present',
      'at': '2026-12-22T14:05:00Z',
      'mine': true,
      'unpaid_piasters': 5000,
      'subscription_id': 'subscription1',
    },
    {
      'student_id': 'st1',
      'student_number': 1002,
      'full_name': 'منى سمير',
      'grade': 'تالتة ثانوي',
      'expected': true,
      'mine': false,
    },
    {
      'student_id': 'st2',
      'student_number': 1003,
      'full_name': 'كريم عادل',
      'expected': true,
      'status': 'excused',
      'mine': false,
    },
    {
      'student_id': 'st3',
      'student_number': 1004,
      'full_name': 'هنا علي',
      'expected': false,
      'status': 'present',
      'at': '2026-12-22T14:07:00Z',
      'other_group': true,
      'mine': false,
    },
  ];

  Future<Result<T>> _change<T>(String call, T value) async {
    calls.add(call);
    final failure = failNext;
    failNext = null;
    return failure == null ? Ok(value) : Err(failure);
  }

  @override
  Future<Result<List<DaySession>>> day(String centerId, {String? date}) async =>
      Ok([
        if (!empty) ...[
          if (date == null)
            DaySession.fromJson(session('old', date: '2026-01-10')),
          DaySession.fromJson(session('cs1', date: date)),
          DaySession.fromJson(session('cs2', date: date, status: 'closed')),
        ],
      ]);

  @override
  Future<Result<SessionSheet>> sheet(String sessionId) async =>
      Ok(SessionSheet.fromJson({...session(sessionId), 'students': students}));

  @override
  Future<Result<String>> create({
    required String subjectId,
    required DateTime startsAt,
    required int minutes,
    String? groupId,
  }) => _change('create $subjectId $groupId $minutes ${startsAt.isUtc}', 'cs3');

  @override
  Future<Result<void>> cancel(String sessionId, String reason) =>
      _change('cancel $sessionId $reason', null);

  @override
  Future<Result<int>> close(String sessionId) => _change('close $sessionId', 1);

  @override
  Future<Result<void>> reopen(String sessionId) =>
      _change('reopen $sessionId', null);

  @override
  Future<Result<RecordOutcome>> record(
    String sessionId,
    RecordTarget target, {
    required String eventId,
    Unpaid unpaid = Unpaid.ask,
    String? reason,
  }) {
    events.add(eventId);
    final who = switch (target) {
      ByCard(:final code) => 'card $code',
      ByNumber(:final number) => 'number $number',
      ById(:final id, :final method) => 'id $id ${method.name}',
    };
    return _change(
      ['record', sessionId, who, unpaid.name, ?reason].join(' '),
      RecordOutcome.fromJson(
        failNext == null && answers.isNotEmpty
            ? answers.removeAt(0)
            : const {
                'result': 'recorded',
                'student': row,
                'at': '2026-12-22T14:05:00Z',
              },
      ),
    );
  }

  @override
  Future<Result<void>> correct(
    String sessionId,
    String studentId,
    AttendanceStatus? status,
    String reason,
  ) => _change('correct $sessionId $studentId ${status?.name} $reason', null);

  @override
  Future<Result<String>> collectCash(
    String subscriptionId,
    Money amount, {
    required String requestId,
  }) => _change('collect $subscriptionId ${amount.piasters}', '2026-9');

  @override
  Future<Result<StudentMonth>> student(String? studentId, Month month) =>
      _change(
        'student $studentId ${month.first}',
        StudentMonth.fromJson({
          'subjects': [
            if (!empty)
              {'subject': 'فيزياء', 'present': 3, 'absent': 1, 'excused': 0},
          ],
          'rows': [
            if (!empty) ...[
              {
                'starts_at': '2026-12-19T14:00:00Z',
                'subject': 'فيزياء',
                'status': 'present',
              },
              {
                'starts_at': '2026-12-12T14:00:00Z',
                'subject': 'فيزياء',
                'status': 'absent',
              },
            ],
          ],
        }),
      );

  @override
  Future<Result<List<StudentTotals>>> totals(
    String centerId,
    Month month, {
    String? subjectId,
    bool absentOnly = false,
  }) => _change('totals $centerId ${month.first} $subjectId $absentOnly', [
    if (!empty)
      StudentTotals.fromJson(const {
        ...row,
        'present': 5,
        'absent': 2,
        'excused': 1,
      }),
  ]);

  @override
  Future<void> share(ExportTable table, ExportFormat format) async =>
      exported.add((table, format));

  Map<String, ExportTable> exportedFiles = {};

  @override
  Future<void> shareAll(Map<String, ExportTable> files) async =>
      exportedFiles = files;
}
