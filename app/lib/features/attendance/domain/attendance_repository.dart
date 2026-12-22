import 'package:centers_app/core/money/money.dart';
import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/features/attendance/domain/attendance_models.dart';

/// Attendance at a center. The server checks every permission again.
abstract interface class AttendanceRepository {
  /// Longest list [totals] returns.
  static const totalsLimit = 2000;

  /// Today's sessions from the timetable, and earlier ones still open.
  /// Another [date] (`yyyy-MM-dd`) shows only that day.
  Future<Result<List<DaySession>>> day(String centerId, {String? date});

  Future<Result<SessionSheet>> sheet(String sessionId);

  /// A session outside the timetable. Refused as a conflict when it exists.
  Future<Result<String>> create({
    required String subjectId,
    required DateTime startsAt,
    required int minutes,
    String? groupId,
  });

  Future<Result<void>> cancel(String sessionId, String reason);

  /// Everyone expected and not recorded becomes absent; returns how many are.
  Future<Result<int>> close(String sessionId);

  Future<Result<void>> reopen(String sessionId);

  /// [eventId] names this one action: sending it again changes nothing.
  Future<Result<RecordOutcome>> record(
    String sessionId,
    RecordTarget target, {
    required String eventId,
    Unpaid unpaid = Unpaid.ask,
    String? reason,
  });

  /// [status] null takes the record back.
  Future<Result<void>> correct(
    String sessionId,
    String studentId,
    AttendanceStatus? status,
    String reason,
  );

  /// Cash for a subscription; returns the receipt number.
  Future<Result<String>> collectCash(
    String subscriptionId,
    Money amount, {
    required String requestId,
  });

  /// The signed-in student for null.
  Future<Result<StudentMonth>> student(String? studentId, Month month);

  /// Counts per student in a month, or with [absentOnly] the absence list.
  Future<Result<List<StudentTotals>>> totals(
    String centerId,
    Month month, {
    String? subjectId,
    bool absentOnly = false,
  });
}
