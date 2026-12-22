import 'dart:async';

import 'package:centers_app/core/error/failure.dart';
import 'package:centers_app/core/json.dart';
import 'package:centers_app/core/money/money.dart';
import 'package:centers_app/core/offline/local_store.dart';
import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/core/time/center_time.dart';
import 'package:centers_app/features/attendance/data/attendance_sync.dart';
import 'package:centers_app/features/attendance/data/local_records.dart';
import 'package:centers_app/features/attendance/data/offline_pack.dart';
import 'package:centers_app/features/attendance/domain/attendance_models.dart';
import 'package:centers_app/features/attendance/domain/attendance_repository.dart';
import 'package:centers_app/features/attendance/domain/offline_attendance.dart';
import 'package:centers_app/features/students/domain/student_models.dart';

/// Attendance that goes on without internet (CLAUDE.md §10, ADR-0030).
///
/// Every call tries the server first. Without internet, sessions and students
/// come from the last [OfflinePack] and records wait in [LocalRecords]; they
/// are sent as soon as anything reaches the server again. The server decides
/// in the end: what it refuses stays here for a person to look at.
class OfflineAttendanceRepository
    implements AttendanceRepository, OfflineAttendance {
  new(
    this._online,
    this._store, {
    required this._loadPack,
    required SendBatch send,
    this._runLater,
    this.wait = const Duration(seconds: 4),
    this._now = DateTime.now,
  }) : _local = LocalRecords(_store) {
    _sync = AttendanceSync(
      _local,
      send,
      onSettled: (r) =>
          _pack(r.centerId)?.mark(r.sessionId, r.student.id, r.at),
    );
  }

  final AttendanceRepository _online;
  final LocalStore _store;
  final Future<Result<Json>> Function(String centerId) _loadPack;

  /// Asks the system to sync once there is internet, even if the app is gone.
  final void Function()? _runLater;

  /// How long a weak network may hold up what the phone can answer itself.
  final Duration wait;
  final DateTime Function() _now;

  final LocalRecords _local;
  late final AttendanceSync _sync;

  final _changes = StreamController<void>.broadcast();
  final _packs = <String, OfflinePack>{};
  final _loading = <String, Future<void>>{};
  String? _packsOf;
  bool _offline = false;
  int _failures = 0;
  DateTime? _tryAfter;
  Timer? _timer;
  Future<bool>? _syncing;

  static const _packKey = 'attendance:';

  /// After a failed request the next ones answer from the phone at once.
  static const _pause = Duration(seconds: 15);

  @override
  Stream<void> get changes => _changes.stream;

  @override
  bool get offline => _offline;

  @override
  List<LocalRecord> get records =>
      _store.userId == null ? const [] : _local.all();

  List<LocalRecord> get _waiting => [
    for (final r in records)
      if (r.problem == null) r,
  ];

  LocalRecord? _waitingFor(String sessionId, String studentId) => _waiting
      .where((r) => r.sessionId == sessionId && r.student.id == studentId)
      .firstOrNull;

  // ------------------------------------------------------------------ packs

  OfflinePack? _pack(String centerId) {
    final user = _store.userId;
    if (_packsOf != user) {
      _packs.clear();
      _packsOf = user;
    }
    final loaded = _packs[centerId];
    if (loaded != null) return loaded;
    final json = _store.read('$_packKey$centerId');
    return json == null ? null : _packs[centerId] = OfflinePack(centerId, json);
  }

  List<String> get _packCenters => [
    for (final key in _store.keys(_packKey)) key.substring(_packKey.length),
  ];

  (OfflinePack, Json)? _session(String id) {
    for (final center in _packCenters) {
      final pack = _pack(center);
      final session = pack?.sessions[id];
      if (session != null) return (pack!, session);
    }
    return null;
  }

  /// Loads what this center needs for working without internet, unless what
  /// is here is younger than [olderThan].
  Future<void> prepare(
    String centerId, {
    Duration olderThan = const Duration(minutes: 2),
  }) {
    final running = _loading[centerId];
    if (running != null) return running;
    final load = _load(centerId, olderThan);
    _loading[centerId] = load;
    return load.whenComplete(() => _loading.remove(centerId));
  }

  Future<void> _load(String centerId, Duration olderThan) async {
    final user = _store.userId;
    final old = _pack(centerId);
    if (user == null ||
        old != null && _now().difference(old.at).abs() < olderThan) {
      return;
    }
    final result = await _loadPack(centerId);
    if (_store.userId != user) return;
    switch (result) {
      case Ok(:final value):
        _store.write('$_packKey$centerId', value);
        _packs[centerId] = OfflinePack(centerId, value);
        _reached();
      case Err(failure: UnauthorizedFailure()):
        _store.delete('$_packKey$centerId');
        _packs.remove(centerId);
      case Err(failure: NetworkFailure()):
        _lost();
      case Err():
    }
  }

  // ------------------------------------------------------------- connection

  void _lost() {
    _tryAfter = _now().add(_pause);
    _failures++;
    _plan();
    if (_offline) return;
    _offline = true;
    _changes.add(null);
  }

  void _reached() {
    _tryAfter = null;
    _failures = 0;
    if (_offline) {
      _offline = false;
      _changes.add(null);
    }
    if (_waiting.isNotEmpty) sync().ignore();
  }

  /// Tries again after 15 s, then 30, 60 and at most 120.
  void _plan() {
    _timer?.cancel();
    if (_store.userId == null || !_offline && _waiting.isEmpty) return;
    final step = _failures.clamp(1, 4) - 1;
    _timer = Timer(_pause * (1 << step), _retry);
  }

  void _retry() {
    if (_waiting.isNotEmpty) {
      sync().ignore();
    } else {
      for (final center in _packCenters) {
        prepare(center, olderThan: Duration.zero).ignore();
      }
    }
  }

  @override
  void resumed() {
    if (_store.userId == null) return;
    _tryAfter = null;
    sync().ignore();
    for (final center in _packCenters) {
      prepare(
        center,
        olderThan: _offline ? Duration.zero : const Duration(minutes: 15),
      ).ignore();
    }
  }

  void dispose() {
    _timer?.cancel();
    _changes.close().ignore();
  }

  /// Runs [call] on the server. When the phone [canAnswer] itself, a weak
  /// network gets only [wait], and one just found missing is not asked.
  Future<Result<T>> _ask<T>(
    Future<Result<T>> Function() call, {
    required bool canAnswer,
  }) async {
    if (canAnswer && (_tryAfter?.isAfter(_now()) ?? false)) {
      return const Err(NetworkFailure(notSent: true));
    }
    final result = canAnswer
        ? await call().timeout(
            wait,
            onTimeout: () => const Err(NetworkFailure()),
          )
        : await call();
    result is Err<T> && result.failure is NetworkFailure ? _lost() : _reached();
    return result;
  }

  // ------------------------------------------------------------------- sync

  @override
  Future<bool> sync() {
    final running = _syncing;
    if (running != null) return running;
    final run = _send();
    _syncing = run;
    return run.whenComplete(() => _syncing = null);
  }

  Future<bool> _send() async {
    if (_store.userId == null) return true;
    final hadWork = _waiting.isNotEmpty;
    // Again for what was recorded meanwhile; an answer without some event must
    // not make this endless.
    for (var i = 0; i < 5 && _waiting.isNotEmpty; i++) {
      final failure = await _sync.run();
      _changes.add(null);
      if (failure is NetworkFailure) _lost();
      if (failure != null) {
        if (failure is! NetworkFailure) {
          _failures++;
          _plan();
        }
        return false;
      }
    }
    if (hadWork) {
      _tryAfter = null;
      _failures = 0;
      if (_offline) {
        _offline = false;
        _changes.add(null);
      }
    }
    _plan();
    return _waiting.isEmpty;
  }

  /// Sends what waits before a screen loads, so that the server's answer has
  /// it, but does not hold up the screen on a weak network.
  Future<void> _sendFirst() async {
    if (_waiting.isEmpty || (_tryAfter?.isAfter(_now()) ?? false)) return;
    await sync().timeout(wait, onTimeout: () => false);
  }

  /// Sends what waits before something that depends on it.
  Future<Failure?> _settle(String sessionId) async {
    if (!_waiting.any((r) => r.sessionId == sessionId)) return null;
    await sync();
    return _waiting.any((r) => r.sessionId == sessionId)
        ? const NetworkFailure(notSent: true)
        : null;
  }

  @override
  Future<void> tryAgain(String id) async {
    _local.setProblem(id, null);
    _changes.add(null);
    await sync();
  }

  @override
  void dismiss(String id) {
    _local.remove(id);
    _changes.add(null);
  }

  // ------------------------------------------------------------------ reads

  @override
  Future<Result<List<DaySession>>> day(String centerId, {String? date}) async {
    final today = CenterTime().businessDate(_now());
    final pack = _pack(centerId);
    final known =
        pack != null &&
        (date == null || date == today || date.compareTo(today) > 0) &&
        (date ?? today).compareTo(_nextDay(pack.today)) <= 0;
    await _sendFirst();
    final result = await _ask(
      () => _online.day(centerId, date: date),
      canAnswer: known,
    );
    if (result is Ok) prepare(centerId).ignore();
    if (!known || !_noInternet(result)) return result;
    return Ok([
      for (final s in pack.sessions.values)
        if (s['business_date'] == (date ?? today) ||
            date == null &&
                (s['business_date']! as String).compareTo(today) < 0 &&
                s['status'] == SessionStatus.scheduled.name)
          DaySession.fromJson({
            ...s,
            'present': {
              for (final m in pack.marks(s).entries)
                if ((m.value! as Json)['status'] == 'present') m.key,
              for (final r in _waiting)
                if (r.sessionId == s['session_id']) r.student.id,
            }.length,
          }),
    ]);
  }

  static bool _noInternet(Result<Object?> result) =>
      result is Err && result.failure is NetworkFailure;

  static String _nextDay(String date) =>
      DateTime.parse('${date}T00:00Z')
          .add(const Duration(days: 1))
          .toIso8601String()
          .substring(0, 10);

  @override
  Future<Result<SessionSheet>> sheet(String sessionId) async {
    final known = _session(sessionId);
    await _sendFirst();
    final result = await _ask(
      () => _online.sheet(sessionId),
      canAnswer: known != null,
    );
    if (known == null || !_noInternet(result)) return result;
    final (pack, session) = known;
    final marks = pack.marks(session);
    final waiting = {
      for (final r in _waiting)
        if (r.sessionId == sessionId) r.student.id: r,
    };
    return Ok(
      SessionSheet.fromJson({
        ...session,
        // Corrections need the server.
        'can_edit': false,
        'students': [
          for (final s in pack.students(session))
            if (_line(session, s, marks, waiting[s['student_id']])
                case final Json line)
              line,
        ],
      }),
    );
  }

  /// One student of the sheet, or null when he has nothing to do with it.
  static Json? _line(Json session, Json student, Json marks, LocalRecord? r) {
    final mark = marks[student['student_id']] as Json?;
    final group = session['group_id'];
    final expected = group == null || student['group_id'] == group;
    if (!expected && mark == null && r == null) return null;
    final present = r != null || mark?['status'] == 'present';
    return {
      ...student,
      'status': r != null ? 'present' : mark?['status'],
      'at': r?.at.toIso8601String() ?? (present ? mark!['at'] : null),
      'other_group': present && student['group_id'] != null && !expected,
      'expected': expected,
      'mine': r != null && r.cash == null && !r.maybeSent,
      'waiting': r != null,
    };
  }

  // -------------------------------------------------------------- recording

  @override
  Future<Result<RecordOutcome>> record(
    String sessionId,
    RecordTarget target, {
    required String eventId,
    Unpaid unpaid = Unpaid.ask,
    String? reason,
  }) async {
    final known = _session(sessionId);
    if (known != null) {
      // His money may be waiting here, so the server would ask for it again.
      final again = _recordedHere(known, target);
      if (again != null) return Ok(again);
    }
    final result = await _ask(
      () => _online.record(
        sessionId,
        target,
        eventId: eventId,
        unpaid: unpaid,
        reason: reason,
      ),
      canAnswer: known != null,
    );
    switch (result) {
      case Ok(
        value: RecordOutcome(
          result: RecordResult.recorded || RecordResult.already,
          :final student?,
          :final at,
        ),
      ):
        known?.$1.mark(sessionId, student.id, at ?? _now());
      case Err(failure: NetworkFailure(:final notSent)) when known != null:
        return _recordHere(known, target, eventId, unpaid, maybeSent: !notSent);
      case _:
    }
    return result;
  }

  RecordOutcome? _recordedHere((OfflinePack, Json) known, RecordTarget target) {
    final (pack, session) = known;
    final student = pack.find(session, target);
    if (student == null) return null;
    final r = _waitingFor(
      session['session_id']! as String,
      student['student_id']! as String,
    );
    return r == null
        ? null
        : RecordOutcome.fromJson({
            'result': RecordResult.already.wire,
            'student': student,
            'at': r.at.toIso8601String(),
            'waiting': true,
            'cash_piasters': r.cash?.piasters,
          });
  }

  Result<RecordOutcome> _recordHere(
    (OfflinePack, Json) known,
    RecordTarget target,
    String eventId,
    Unpaid unpaid, {
    required bool maybeSent,
  }) {
    final (pack, session) = known;
    if (session['status'] != SessionStatus.scheduled.name) {
      return const Err(ConflictFailure());
    }
    final today = CenterTime().businessDate(_now());
    if ((session['business_date']! as String).compareTo(today) > 0) {
      return const Err(ValidationFailure());
    }
    final student = pack.find(session, target);
    if (student == null) {
      return Ok(
        RecordOutcome.fromJson({'result': RecordResult.notOnPhone.wire}),
      );
    }
    final id = student['student_id']! as String;
    final mark = pack.marks(session)[id] as Json?;
    if (mark?['status'] == 'present') {
      return Ok(
        RecordOutcome.fromJson({
          'result': RecordResult.already.wire,
          'student': student,
          'at': mark!['at'],
        }),
      );
    }
    if (student['allowed'] != true) {
      return Ok(
        RecordOutcome.fromJson({
          'result': RecordResult.noSubscription.wire,
          'student': student,
        }),
      );
    }

    final price = pack.price(session);
    var coverage = student['coverage'] as String?;
    // The phone's own records of today used sessions too.
    final used = _waiting
        .where(
          (r) =>
              r.student.id == id &&
              pack.sessions[r.sessionId]?['subject_id'] ==
                  session['subject_id'],
        )
        .length;
    var left = student['sessions_left'] as int?;
    if (left != null) {
      left = left - used - 1;
      if (left < 0) {
        left = null;
        if (price != null) coverage = null;
      }
    }
    final mustPay = coverage == null && price != null && price > 0;
    if (mustPay && unpaid == Unpaid.ask) {
      return Ok(
        RecordOutcome.fromJson({
          'result': RecordResult.mustPay.wire,
          'student': student,
          'price_piasters': price,
        }),
      );
    }

    final cash = mustPay && unpaid == Unpaid.paidCash ? price : null;
    final at = _now();
    final group = session['group_id'];
    _local.add(
      LocalRecord(
        id: eventId,
        centerId: pack.centerId,
        sessionId: session['session_id']! as String,
        sessionTitle: ClassSession.fromJson(session).title,
        student: StudentRow.fromJson(student),
        method: switch (target) {
          ByCard() => AttendanceMethod.scan.name,
          ByNumber() => AttendanceMethod.typed.name,
          ById(:final method) => method.name,
        },
        at: at,
        cash: cash == null ? null : Money.fromPiasters(cash),
        maybeSent: maybeSent,
      ),
    );
    _runLater?.call();
    _plan();
    _changes.add(null);

    final endsOn = coverage == null ? null : student['ends_on'] as String?;
    final due =
        (student['due_piasters'] as int? ?? 0) +
        (mustPay && cash == null ? price : 0);
    return Ok(
      RecordOutcome.fromJson({
        'result': RecordResult.recorded.wire,
        'student': student,
        'at': at.toIso8601String(),
        'other_group':
            group != null &&
            student['group_id'] != null &&
            student['group_id'] != group,
        'coverage': mustPay ? 'per_session' : coverage,
        'sessions_left': coverage == null ? null : left,
        'ends_on': endsOn,
        'ending':
            left != null && left <= pack.endingSessions ||
            endsOn != null &&
                DateTime.parse(endsOn)
                        .difference(DateTime.parse(today))
                        .inDays <=
                    pack.endingDays,
        // Only who may collect was told anything about debts.
        'due_piasters': due > 0 ? due : null,
        'waiting': true,
        'cash_piasters': cash,
      }),
    );
  }

  @override
  Future<Result<void>> correct(
    String sessionId,
    String studentId,
    AttendanceStatus? status,
    String reason,
  ) async {
    final r = _waitingFor(sessionId, studentId);
    // Cash that was taken is never made to disappear here.
    if (r != null && status == null && r.cash == null && !r.maybeSent) {
      _local.remove(r.id);
      _changes.add(null);
      return const Ok(null);
    }
    return await _after(
      sessionId,
      () => _online.correct(sessionId, studentId, status, reason),
    );
  }

  // ----------------------------------------------- what needs the internet

  Future<Result<T>> _after<T>(
    String sessionId,
    Future<Result<T>> Function() call,
  ) async => switch (await _settle(sessionId)) {
    final failure? => Err(failure),
    null => await _ask(call, canAnswer: false),
  };

  @override
  Future<Result<int>> close(String sessionId) =>
      _after(sessionId, () => _online.close(sessionId));

  @override
  Future<Result<void>> cancel(String sessionId, String reason) =>
      _after(sessionId, () => _online.cancel(sessionId, reason));

  @override
  Future<Result<void>> reopen(String sessionId) =>
      _after(sessionId, () => _online.reopen(sessionId));

  @override
  Future<Result<String>> create({
    required String subjectId,
    required DateTime startsAt,
    required int minutes,
    String? groupId,
  }) => _online.create(
    subjectId: subjectId,
    startsAt: startsAt,
    minutes: minutes,
    groupId: groupId,
  );

  @override
  Future<Result<String>> collectCash(
    String subscriptionId,
    Money amount, {
    required String requestId,
  }) => _online.collectCash(subscriptionId, amount, requestId: requestId);

  @override
  Future<Result<StudentMonth>> student(String? studentId, Month month) =>
      _online.student(studentId, month);

  @override
  Future<Result<List<StudentTotals>>> totals(
    String centerId,
    Month month, {
    String? subjectId,
    bool absentOnly = false,
  }) => _online.totals(
    centerId,
    month,
    subjectId: subjectId,
    absentOnly: absentOnly,
  );
}
