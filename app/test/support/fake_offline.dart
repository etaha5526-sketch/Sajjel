import 'dart:async';

import 'package:centers_app/core/money/money.dart';
import 'package:centers_app/features/attendance/domain/offline_attendance.dart';
import 'package:centers_app/features/students/domain/student_models.dart';

/// Records waiting on the phone, in memory. [calls] holds what was asked.
class FakeOffline implements OfflineAttendance {
  final _changes = StreamController<void>.broadcast();
  final calls = <String>[];

  @override
  bool offline = true;

  @override
  List<LocalRecord> records = [];

  @override
  Stream<void> get changes => _changes.stream;

  void changed() => _changes.add(null);

  static LocalRecord record(int n, {int? cash, SyncProblem? problem}) =>
      LocalRecord(
        id: 'e$n',
        centerId: 'c1',
        sessionId: 'cs1',
        sessionTitle: 'فيزياء · تالتة ثانوي · مجموعة السبت',
        student: StudentRow(id: 'st$n', number: 1000 + n, name: 'منى سمير $n'),
        method: 'scan',
        at: DateTime.utc(2026, 12, 22, 14, n),
        cash: cash == null ? null : Money.fromPiasters(cash),
        problem: problem,
      );

  @override
  Future<bool> sync() async {
    calls.add('sync');
    if (offline) return false;
    records = [
      for (final r in records)
        if (r.problem != null) r,
    ];
    changed();
    return true;
  }

  @override
  Future<void> tryAgain(String id) async => calls.add('again $id');

  @override
  void dismiss(String id) {
    calls.add('dismiss $id');
    records = [
      for (final r in records)
        if (r.id != id) r,
    ];
    changed();
  }

  @override
  void resumed() {}
}
