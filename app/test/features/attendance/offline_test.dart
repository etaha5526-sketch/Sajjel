import 'dart:async';
import 'dart:io';

import 'package:centers_app/core/error/failure.dart';
import 'package:centers_app/core/json.dart';
import 'package:centers_app/core/offline/local_store.dart';
import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/core/time/center_time.dart';
import 'package:centers_app/core/uuid.dart';
import 'package:centers_app/features/attendance/data/attendance_sync.dart';
import 'package:centers_app/features/attendance/data/local_records.dart';
import 'package:centers_app/features/attendance/data/offline_attendance_repository.dart';
import 'package:centers_app/features/attendance/data/offline_pack.dart';
import 'package:centers_app/features/attendance/domain/attendance_models.dart';
import 'package:centers_app/features/attendance/domain/offline_attendance.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_attendance.dart';

const _offline = Err<Never>(NetworkFailure(notSent: true));

/// The server: records by (session, student), payments by event.
class _Server extends FakeAttendance {
  bool up = true;

  /// The next batch is stored, but its answer is lost.
  bool loseAnswer = false;
  int batches = 0;
  final present = <String, String>{};
  final paid = <String, int>{};
  final refuse = <String, String>{};
  Failure? batchFailure;
  late Json pack;

  Future<Result<Json>> loadPack(String centerId) async =>
      await Future.value(up ? Ok(pack) : _offline);

  Future<Result<List<Json>>> sync(String centerId, List<Json> events) async {
    if (!up) return _offline;
    if (batchFailure case final failure?) return Err(failure);
    batches++;
    final answers = [
      for (final e in events)
        () {
          final student = e['student_id']! as String;
          final id = e['id']! as String;
          final problem = refuse[student];
          if (problem == 'cash_left') {
            present['${e['session_id']}/$student'] = id;
            return {'id': id, 'result': 'recorded', 'cash_left_piasters': 1000};
          }
          if (problem != null) return {'id': id, 'result': problem};
          final had = present.putIfAbsent(
            '${e['session_id']}/$student',
            () => id,
          );
          if (e['cash_piasters'] case final int cash) paid[id] = cash;
          return {'id': id, 'result': had == id ? 'recorded' : 'already'};
        }(),
    ];
    if (loseAnswer) {
      loseAnswer = false;
      return const Err(NetworkFailure());
    }
    return Ok(answers);
  }

  @override
  Future<Result<RecordOutcome>> record(
    String sessionId,
    RecordTarget target, {
    required String eventId,
    Unpaid unpaid = Unpaid.ask,
    String? reason,
  }) async => up
      ? await super.record(
          sessionId,
          target,
          eventId: eventId,
          unpaid: unpaid,
          reason: reason,
        )
      : _offline;

  @override
  Future<Result<List<DaySession>>> day(String centerId, {String? date}) async =>
      up ? await super.day(centerId, date: date) : _offline;

  @override
  Future<Result<SessionSheet>> sheet(String sessionId) async =>
      up ? await super.sheet(sessionId) : _offline;

  @override
  Future<Result<int>> close(String sessionId) async =>
      up ? await super.close(sessionId) : _offline;

  @override
  Future<Result<void>> correct(
    String sessionId,
    String studentId,
    AttendanceStatus? status,
    String reason,
  ) async =>
      up ? await super.correct(sessionId, studentId, status, reason) : _offline;
}

Json _student(int n, [Json more = const {}]) => {
  'student_id': 'st$n',
  'student_number': 1000 + n,
  'full_name': 'طالب $n',
  'group_id': 'g1',
  'card': OfflinePack.cardHash('CP1.token$n'),
  'allowed': true,
  'coverage': 'monthly',
  'ends_on': '2099-01-01',
  ...more,
};

void main() {
  late Directory dir;
  late LocalStore store;
  late _Server server;
  late OfflineAttendanceRepository repo;
  var user = 'u1';
  var scheduled = 0;
  final today = CenterTime().businessDate(DateTime.now());

  OfflineAttendanceRepository open() {
    store = LocalStore(
      LocalStore.openDatabase('${dir.path}/offline.db', 'a' * 64),
      () => user,
    );
    return OfflineAttendanceRepository(
      server,
      store,
      loadPack: server.loadPack,
      send: server.sync,
      runLater: () => scheduled++,
      wait: const Duration(milliseconds: 100),
    );
  }

  Json session(String id, {String? date, String? group = 'g1'}) => {
    ...server.session(id, date: date),
    'subject_id': 'sub1',
    'group_id': group,
    'marks': <String, Object?>{},
  };

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('offline');
    user = 'u1';
    scheduled = 0;
    server = _Server();
    final pack = <String, Object?>{
      'at': DateTime.now().toUtc().toIso8601String(),
      'today': today,
      'ending_sessions': 2,
      'ending_days': 5,
      'sessions': [
        session('s1')
          ..['marks'] = {
            'st9': <String, Object?>{
              'status': 'present',
              'at': '${today}T00:01:00Z',
            },
            'st8': <String, Object?>{'status': 'absent'},
          },
        session('s2', group: 'g2'),
      ],
      'subjects': [
        {
          'subject_id': 'sub1',
          'price_piasters': 5000,
          'students': [
            _student(1),
            _student(2, {
              'coverage': 'session_bundle',
              'sessions_left': 2,
              'ends_on': null,
            }),
            _student(3, {'coverage': null, 'ends_on': null}),
            _student(4, {'allowed': false, 'coverage': null}),
            for (var n = 8; n <= 300; n++) _student(n),
          ],
        },
      ],
    };
    server.pack = pack;
    repo = open();
    await repo.prepare('c1');
    server.up = false;
  });

  tearDown(() {
    repo.dispose();
    store.db.close();
    dir.deleteSync(recursive: true);
  });

  Future<RecordOutcome> scan(
    RecordTarget target, {
    String session = 's1',
    Unpaid unpaid = Unpaid.ask,
    String? eventId,
  }) async {
    final result = await repo.record(
      session,
      target,
      eventId: eventId ?? newUuid(),
      unpaid: unpaid,
    );
    return (result as Ok<RecordOutcome>).value;
  }

  test('200 records offline, killed in the middle of sending: each student '
      'reaches the server once and nothing is lost', () async {
    for (var n = 10; n < 210; n++) {
      final o = await scan(ByCard('CP1.token$n'));
      expect(o.result, RecordResult.recorded);
      expect(o.waiting, true);
    }
    expect(repo.records, hasLength(200));
    expect(repo.offline, true);
    expect(scheduled, 200);

    // The first batch arrives, its answer does not, and the app is killed.
    server
      ..up = true
      ..loseAnswer = true;
    expect(await repo.sync(), false);
    expect(server.present, hasLength(AttendanceSync.batchSize));
    repo.dispose();
    store.db.close();

    repo = open();
    expect(repo.records, hasLength(200));
    // The app and the background task at the same time.
    await Future.wait([
      repo.sync(),
      AttendanceSync(LocalRecords(store), server.sync).run(),
    ]);
    expect(repo.records, isEmpty);
    expect(server.present, hasLength(200));
    expect(repo.offline, false);
  });

  test('finds by card, number and id; unknown ones are not recorded', () async {
    expect((await scan(const ByNumber(1010))).student!.name, 'طالب 10');
    expect((await scan(const ById('st11'))).student!.number, 1011);
    expect(
      (await scan(const ByCard('CP1.other'))).result,
      RecordResult.notOnPhone,
    );
    expect(repo.records.map((r) => r.method), ['typed', 'manual']);
  });

  test('nobody twice, here or from what the server knew', () async {
    await scan(const ById('st1'));
    expect((await scan(const ById('st1'))).result, RecordResult.already);
    expect((await scan(const ById('st9'))).result, RecordResult.already);
    // Absent becomes present.
    expect((await scan(const ById('st8'))).result, RecordResult.recorded);
    expect(repo.records, hasLength(2));
  });

  test('money: asks, keeps the cash, and never asks twice', () async {
    final id = newUuid();
    final ask = await scan(const ById('st3'), eventId: id);
    expect(ask.result, RecordResult.mustPay);
    expect(ask.price!.piasters, 5000);
    expect(repo.records, isEmpty);
    final paid = await scan(
      const ById('st3'),
      unpaid: Unpaid.paidCash,
      eventId: id,
    );
    expect(paid.cash!.piasters, 5000);
    expect(paid.receipt, null);
    // Also with internet, while his money still waits here.
    server.up = true;
    expect((await scan(const ById('st3'))).cash!.piasters, 5000);
    expect(server.calls, isEmpty);
    // Cash that was taken cannot be undone away.
    server.up = false;
    expect(await repo.correct('s1', 'st3', null, 'undo'), isA<Err<void>>());
    expect(repo.records.single.cash!.piasters, 5000);
    server.up = true;
    expect(repo.offline, true);
    expect(await repo.sync(), true);
    expect(repo.offline, false);
    expect(server.paid, {id: 5000});
  });

  test('letting in without paying shows the debt', () async {
    final o = await scan(const ById('st3'), unpaid: Unpaid.letIn);
    expect(o.perSession, true);
    expect(o.due!.piasters, 5000);
    expect(repo.records.single.cash, null);
  });

  test('without a subscription or price he is refused', () async {
    expect((await scan(const ById('st4'))).result, RecordResult.noSubscription);
    expect(repo.records, isEmpty);
  });

  test('counts the sessions its own records use', () async {
    final first = await scan(const ById('st2'));
    expect(first.sessionsLeft, 1);
    expect(first.ending, true);
    final other = await scan(const ById('st2'), session: 's2');
    expect(other.sessionsLeft, 0);
    expect(other.otherGroup, true);
  });

  test('the day and the sheet show what is recorded here', () async {
    await scan(const ById('st1'));
    await scan(const ById('st2'), session: 's2');
    final day = (await repo.day('c1') as Ok<List<DaySession>>).value;
    expect([for (final d in day) d.present], [2, 1]);
    final sheet = (await repo.sheet('s1') as Ok<SessionSheet>).value;
    expect(sheet.canEdit, false);
    expect(sheet.open, true);
    final mine = sheet.students.firstWhere((s) => s.student.id == 'st1');
    expect((mine.waiting, mine.mine), (true, true));
    // Only his record brings a student of another group in.
    final other = (await repo.sheet('s2') as Ok<SessionSheet>).value;
    expect(other.students.single.otherGroup, true);
    expect(other.students.single.expected, false);
    // Another day is not on the phone.
    expect(await repo.day('c1', date: '2020-01-01'), isA<Err<Object?>>());
  });

  test('a record that never left can be taken back', () async {
    await scan(const ById('st1'));
    expect(await repo.correct('s1', 'st1', null, 'undo'), isA<Ok<void>>());
    expect(repo.records, isEmpty);
  });

  test('a record that may have arrived is taken back by the server', () async {
    await scan(const ById('st1'));
    server
      ..up = true
      ..loseAnswer = true;
    await repo.sync();
    server.up = false;
    expect(await repo.correct('s1', 'st1', null, 'undo'), isA<Err<void>>());
    server.up = true;
    expect(await repo.correct('s1', 'st1', null, 'undo'), isA<Ok<void>>());
    expect(server.calls, ['correct s1 st1 null undo']);
    expect(repo.records, isEmpty);
  });

  test('ending a session sends its records first', () async {
    await scan(const ById('st1'));
    expect(await repo.close('s1'), isA<Err<int>>());
    expect(server.calls, isEmpty);
    server.up = true;
    expect(await repo.close('s1'), isA<Ok<int>>());
    expect(server.present, hasLength(1));
    expect(server.calls, ['close s1']);
  });

  test('what the server refuses waits for a person', () async {
    server.refuse.addAll({
      'st1': 'no_subscription',
      'st10': 'cash_left',
      'st11': 'something_new',
    });
    for (final id in ['st1', 'st10', 'st11', 'st12']) {
      await scan(ById(id));
    }
    server.up = true;
    expect(await repo.sync(), true);
    final by = {for (final r in repo.records) r.student.id: r};
    expect(by.keys, {'st1', 'st10', 'st11'});
    expect(by['st1']!.problem, SyncProblem.noSubscription);
    expect(by['st10']!.problem, SyncProblem.cashLeft);
    expect(by['st10']!.cash!.piasters, 1000);
    expect(by['st11']!.problem, SyncProblem.refused);

    server.refuse.clear();
    await repo.tryAgain(by['st1']!.id);
    expect(server.present, contains('s1/st1'));
    repo
      ..dismiss(by['st10']!.id)
      ..dismiss(by['st11']!.id);
    expect(repo.records, isEmpty);
  });

  test('a batch refused as a whole does not block or lose anything', () async {
    await scan(const ById('st1'));
    await scan(const ById('st2'));
    server
      ..up = true
      ..batchFailure = const UnauthorizedFailure();
    await repo.sync();
    expect(repo.records.map((r) => r.problem), [
      SyncProblem.refused,
      SyncProblem.refused,
    ]);
    // A server fault only makes it wait.
    server.batchFailure = const UnexpectedFailure();
    await repo.tryAgain(repo.records.first.id);
    expect(repo.records.first.problem, null);
  });

  test('a weak network does not hold up a scan', () async {
    server.up = true;
    final slow = OfflineAttendanceRepository(
      _Never(),
      store,
      loadPack: server.loadPack,
      send: server.sync,
      wait: const Duration(milliseconds: 50),
    );
    addTearDown(slow.dispose);
    final result = await slow.record(
      's1',
      const ById('st1'),
      eventId: newUuid(),
    );
    expect((result as Ok<RecordOutcome>).value.waiting, true);
    expect(slow.records.single.maybeSent, true);
  });

  test('with internet the server answers and the phone remembers', () async {
    server.up = true;
    server.answers.add({
      'result': 'recorded',
      'student': _student(1),
      'at': '${today}T00:05:00Z',
    });
    expect((await scan(const ById('st1'))).waiting, false);
    server.up = false;
    expect((await scan(const ById('st1'))).result, RecordResult.already);
    expect(repo.records, isEmpty);
  });

  test('another user on the same phone sees none of it', () async {
    await scan(const ById('st1'));
    user = 'u2';
    store.forgetOthers();
    expect(repo.records, isEmpty);
    expect(await repo.day('c1'), isA<Err<Object?>>());
    user = 'u1';
    expect(repo.records, hasLength(1));
    // Sessions and students went; what waits did not.
    expect(await repo.day('c1'), isA<Err<Object?>>());
  });
}

class _Never extends FakeAttendance {
  @override
  Future<Result<RecordOutcome>> record(
    String sessionId,
    RecordTarget target, {
    required String eventId,
    Unpaid unpaid = Unpaid.ask,
    String? reason,
  }) => Completer<Result<RecordOutcome>>().future;
}
