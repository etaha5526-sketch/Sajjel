import 'package:centers_app/core/error/failure.dart';
import 'package:centers_app/core/json.dart';
import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/features/guardians/domain/message_models.dart';
import 'package:centers_app/features/guardians/domain/message_repository.dart';

/// Guardian messages in memory. Records every call in [calls].
class FakeMessages implements MessageRepository {
  final calls = <String>[];
  Failure? failNext;
  bool enabled = true;
  bool ready = true;
  MessageSwitches switches = (weekly: true, absence: true, ending: true);
  String? text = 'السلام عليكم، ده تقرير متابعة علي حسن.\nالحضور: حضر 2 وغاب 1';

  Json row(
    String id,
    String kind,
    String status, {
    String? error,
    bool canRetry = false,
    int? cost,
  }) => {
    'id': id,
    'created_at': '2026-12-22T15:0$id:00.123456+00:00',
    'student_name': 'علي حسن',
    'guardian_name': 'حسن أحمد',
    'kind': kind,
    'status': status,
    'error_code': error,
    'cost_piasters': cost,
    'can_retry': canRetry,
  };

  late List<Json> rows = [
    row('9', 'weekly_report', 'pending'),
    row('8', 'absence_alert', 'delivered', cost: 75),
    row('7', 'weekly_report', 'dead', error: 'unknown_result', canRetry: true),
    row('6', 'absence_alert', 'dead', error: '131026', canRetry: true),
    row('5', 'subscription_ending', 'skipped', error: 'no_consent'),
    row('4', 'subscription_expired', 'dead', error: '470'),
  ];

  Future<Result<T>> _answer<T>(String call, T value) async {
    final failure = failNext;
    failNext = null;
    if (failure != null) return Err(failure);
    calls.add(call);
    return Ok(value);
  }

  @override
  Future<Result<MessagesHome>> home() => _answer(
    'home',
    MessagesHome.fromJson({
      'enabled': enabled,
      'ready': ready,
      'weekly': switches.weekly,
      'absence': switches.absence,
      'ending': switches.ending,
      'weekday': 5,
      'time': '18:00',
      'price': 75,
      'consents': {'agreed': 180, 'waiting': 14, 'no_guardian': 6},
      'month': {
        'waiting': 1,
        'sent': 520,
        'delivered': 498,
        'failed': 7,
        'skipped': 3,
        'cost': 39000,
      },
    }),
  );

  @override
  Future<Result<void>> saveSwitches(MessageSwitches switches) async {
    final result = await _answer<void>('switches $switches', null);
    if (result is Ok) this.switches = switches;
    return result;
  }

  @override
  Future<Result<List<ConsentRow>>> consents(
    ConsentState state, {
    ConsentRow? after,
  }) => _answer('consents ${state.wire} ${after?.number}', [
    ConsentRow.fromJson({
      'student_id': 's1',
      'student_number': 1001,
      'full_name': 'علي حسن',
      'guardian_name': state == ConsentState.noGuardian ? null : 'حسن أحمد',
      'guardian_phone': state == ConsentState.noGuardian ? null : '01000000000',
      'stopped_at': state == ConsentState.waiting
          ? '2026-12-20T10:00:00Z'
          : null,
    }),
  ]);

  @override
  Future<Result<List<MessageRow>>> log(
    MessageFilter? filter, {
    MessageRow? after,
  }) => _answer(
    'log ${filter?.name} ${after?.id}',
    jsonList(rows, MessageRow.fromJson),
  );

  @override
  Future<Result<void>> retry(String id) => _answer('retry $id', null);

  @override
  Future<Result<String?>> preview(String? studentId) =>
      _answer('preview $studentId', text);
}
