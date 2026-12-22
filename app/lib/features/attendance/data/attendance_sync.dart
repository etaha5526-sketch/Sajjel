import 'package:centers_app/core/error/failure.dart';
import 'package:centers_app/core/json.dart';
import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/features/attendance/data/local_records.dart';
import 'package:centers_app/features/attendance/domain/offline_attendance.dart';

/// Calls `sync_attendance`; one answer per event.
typedef SendBatch = Future<Result<List<Json>>> Function(
  String centerId,
  List<Json> events,
);

/// Sends waiting records in batches. Used by the app and by the background
/// task; both at once is safe because the server knows every event by its id.
class AttendanceSync {
  const new(this._records, this._send, {this.onSettled});

  final LocalRecords _records;
  final SendBatch _send;

  /// Told each record the server has now.
  final void Function(LocalRecord record)? onSettled;

  static const batchSize = 50;

  /// Null when everything got an answer, or what stopped it.
  Future<Failure?> run() async {
    final waiting = [
      for (final r in _records.all())
        if (r.problem == null) r,
    ];
    final centers = {for (final r in waiting) r.centerId};
    for (final center in centers) {
      final mine = [
        for (final r in waiting)
          if (r.centerId == center) r,
      ];
      for (var i = 0; i < mine.length; i += batchSize) {
        final failure = await _batch(
          center,
          mine.skip(i).take(batchSize).toList(),
        );
        if (failure != null) return failure;
      }
    }
    return null;
  }

  Future<Failure?> _batch(String center, List<LocalRecord> batch) async {
    _records.sending([for (final r in batch) r.id]);
    final result = await _send(center, [
      for (final r in batch)
        {
          'id': r.id,
          'session_id': r.sessionId,
          'student_id': r.student.id,
          'method': r.method,
          'recorded_at': r.at.toUtc().toIso8601String(),
          'cash_piasters': ?r.cash?.piasters,
        },
    ]);
    switch (result) {
      case Ok(:final value):
        final answers = {for (final a in value) a['id']! as String: a};
        for (final r in batch) {
          final answer = answers[r.id];
          if (answer != null) _settle(r, answer);
        }
        return null;
      // The server refuses the batch as a whole, whatever is in it.
      case Err(
        failure: UnauthorizedFailure() ||
            ValidationFailure() ||
            NotFoundFailure() ||
            ConflictFailure(),
      ):
        if (batch.length == 1) {
          _records.setProblem(batch.single.id, SyncProblem.refused);
          return null;
        }
        // One bad record must not hold back the others.
        for (final r in batch) {
          final failure = await _batch(center, [r]);
          if (failure != null) return failure;
        }
        return null;
      case Err(:final failure):
        return failure;
    }
  }

  void _settle(LocalRecord r, Json answer) {
    final cashLeft = answer['cash_left_piasters'] as int?;
    final result = answer['result'];
    if (result != 'recorded' && result != 'already') {
      _records.setProblem(r.id, SyncProblem.parse(result));
      return;
    }
    onSettled?.call(r);
    if (cashLeft == null) {
      _records.remove(r.id);
    } else {
      _records.setProblem(r.id, SyncProblem.cashLeft, cashLeft: cashLeft);
    }
  }
}
