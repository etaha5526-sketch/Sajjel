import 'package:centers_app/core/json.dart';
import 'package:centers_app/core/money/money.dart';
import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/core/supabase/supabase_gateway.dart';
import 'package:centers_app/features/attendance/domain/attendance_models.dart';
import 'package:centers_app/features/attendance/domain/attendance_repository.dart';

class SupabaseAttendanceRepository implements AttendanceRepository {
  const new(this._gateway);

  final SupabaseGateway _gateway;

  /// Sessions and students of these days, for working without internet.
  Future<Result<Json>> offlinePack(String centerId) => _gateway.rpc(
    'offline_pack',
    params: {'p_center_id': centerId},
    parse: (data) => data! as Json,
  );

  /// Sends records made without internet; one answer per event.
  Future<Result<List<Json>>> sync(String centerId, List<Json> events) =>
      _gateway.rpc(
        'sync_attendance',
        params: {'p_center_id': centerId, 'p_events': events},
        parse: (data) => jsonList(data, (a) => a),
      );

  @override
  Future<Result<List<DaySession>>> day(String centerId, {String? date}) =>
      _gateway.rpc(
        'session_day',
        params: {'p_center_id': centerId, 'p_date': date},
        parse: (data) => jsonList(data, DaySession.fromJson),
      );

  @override
  Future<Result<SessionSheet>> sheet(String sessionId) => _gateway.rpc(
    'session_sheet',
    params: {'p_session_id': sessionId},
    parse: (data) => SessionSheet.fromJson(data! as Json),
  );

  @override
  Future<Result<String>> create({
    required String subjectId,
    required DateTime startsAt,
    required int minutes,
    String? groupId,
  }) => _gateway.rpc(
    'create_session',
    params: {
      'p_subject_id': subjectId,
      'p_starts_at': startsAt.toUtc().toIso8601String(),
      'p_minutes': minutes,
      'p_group_id': groupId,
    },
    parse: (data) => data! as String,
  );

  @override
  Future<Result<void>> cancel(String sessionId, String reason) => _gateway.rpc(
    'cancel_session',
    params: {'p_session_id': sessionId, 'p_reason': reason},
    parse: (_) {},
  );

  @override
  Future<Result<int>> close(String sessionId) => _gateway.rpc(
    'close_session',
    params: {'p_session_id': sessionId},
    parse: (data) => data! as int,
  );

  @override
  Future<Result<void>> reopen(String sessionId) => _gateway.rpc(
    'reopen_session',
    params: {'p_session_id': sessionId},
    parse: (_) {},
  );

  @override
  Future<Result<RecordOutcome>> record(
    String sessionId,
    RecordTarget target, {
    required String eventId,
    Unpaid unpaid = Unpaid.ask,
    String? reason,
  }) => _gateway.rpc(
    'record_attendance',
    params: {
      'p_session_id': sessionId,
      'p_event_id': eventId,
      ...switch (target) {
        ByCard(:final code) => {
          'p_card': code,
          'p_method': AttendanceMethod.scan.name,
        },
        ByNumber(:final number) => {
          'p_student_number': number,
          'p_method': AttendanceMethod.typed.name,
        },
        ById(:final id, :final method) => {
          'p_student_id': id,
          'p_method': method.name,
        },
      },
      'p_let_in': unpaid == Unpaid.letIn,
      if (unpaid == Unpaid.paidCash) 'p_pay_method': 'cash',
      'p_reason': ?reason,
    },
    parse: (data) => RecordOutcome.fromJson(data! as Json),
  );

  @override
  Future<Result<void>> correct(
    String sessionId,
    String studentId,
    AttendanceStatus? status,
    String reason,
  ) => _gateway.rpc(
    'correct_attendance',
    params: {
      'p_session_id': sessionId,
      'p_student_id': studentId,
      'p_status': status?.name ?? 'void',
      'p_reason': reason,
    },
    parse: (_) {},
  );

  @override
  Future<Result<String>> collectCash(
    String subscriptionId,
    Money amount, {
    required String requestId,
  }) => _gateway.rpc(
    'collect_payment',
    params: {
      'p_subscription_id': subscriptionId,
      'p_amount_piasters': amount.piasters,
      'p_method': 'cash',
      'p_request_id': requestId,
    },
    parse: (data) =>
        ((data! as List).single as Json)['receipt_number']! as String,
  );

  @override
  Future<Result<StudentMonth>> student(String? studentId, Month month) =>
      _gateway.rpc(
        'student_attendance',
        params: {'p_student_id': studentId, 'p_month': month.first},
        parse: (data) => StudentMonth.fromJson(data! as Json),
      );

  @override
  Future<Result<List<StudentTotals>>> totals(
    String centerId,
    Month month, {
    String? subjectId,
    bool absentOnly = false,
  }) => _gateway.rpc(
    'attendance_summary',
    params: {
      'p_center_id': centerId,
      'p_from': month.first,
      'p_to': month.last,
      'p_subject_id': subjectId,
      'p_absent_only': absentOnly,
    },
    parse: (data) => jsonList(data, StudentTotals.fromJson),
  );
}
