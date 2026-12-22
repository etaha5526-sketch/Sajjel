import 'package:centers_app/core/money/money.dart';
import 'package:centers_app/core/offline/local_store.dart';
import 'package:centers_app/features/attendance/domain/offline_attendance.dart';
import 'package:centers_app/features/students/domain/student_models.dart';
import 'package:sqlite3/sqlite3.dart';

/// The table of records that wait to be sent, or for somebody to look at them.
class LocalRecords {
  const new(this._store);

  final LocalStore _store;

  Database get _db => _store.db;

  List<LocalRecord> all() => [
    for (final r in _db.select(
      'select * from attendance_events where user_id = ? '
      'order by recorded_at, id',
      [_store.userId],
    ))
      _parse(r),
  ];

  static LocalRecord _parse(Row r) {
    final problem = r['problem'] as String?;
    final cash =
        (problem == SyncProblem.cashLeft.wire
                ? r['cash_left_piasters']
                : r['cash_piasters'])
            as int?;
    return LocalRecord(
      id: r['id'] as String,
      centerId: r['center_id'] as String,
      sessionId: r['session_id'] as String,
      sessionTitle: r['session_title'] as String,
      student: StudentRow(
        id: r['student_id'] as String,
        number: r['student_number'] as int,
        name: r['student_name'] as String,
      ),
      method: r['method'] as String,
      at: DateTime.parse(r['recorded_at'] as String),
      cash: cash == null ? null : Money.fromPiasters(cash),
      problem: problem == null ? null : SyncProblem.parse(problem),
      maybeSent: r['maybe_sent'] == 1,
    );
  }

  void add(LocalRecord e) => _db.execute(
    'insert or ignore into attendance_events (id, user_id, center_id, '
    'session_id, session_title, student_id, student_number, student_name, '
    'method, cash_piasters, recorded_at, maybe_sent) '
    'values (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
    [
      e.id,
      _store.userId,
      e.centerId,
      e.sessionId,
      e.sessionTitle,
      e.student.id,
      e.student.number,
      e.student.name,
      e.method,
      e.cash?.piasters,
      e.at.toUtc().toIso8601String(),
      if (e.maybeSent) 1 else 0,
    ],
  );

  void remove(String id) =>
      _db.execute('delete from attendance_events where id = ?', [id]);

  /// Before a batch leaves: from here on only the server knows what it got.
  void sending(Iterable<String> ids) {
    for (final id in ids) {
      _db.execute('update attendance_events set maybe_sent = 1 where id = ?', [
        id,
      ]);
    }
  }

  /// A null [problem] makes it wait to be sent again.
  void setProblem(String id, SyncProblem? problem, {int? cashLeft}) =>
      _db.execute(
        'update attendance_events set problem = ?, cash_left_piasters = ? '
        'where id = ?',
        [problem?.wire, cashLeft, id],
      );
}
