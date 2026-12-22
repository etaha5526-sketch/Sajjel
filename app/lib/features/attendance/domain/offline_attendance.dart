import 'package:centers_app/core/money/money.dart';
import 'package:centers_app/features/students/domain/student_models.dart';

/// Why the server did not take a record that was made without internet.
enum SyncProblem {
  noSubscription('no_subscription'),
  notInSubject('not_in_subject'),
  notFound('not_found'),
  sessionNotFound('session_not_found'),
  sessionCancelled('session_cancelled'),
  sessionClosed('session_closed'),
  tooOld('too_old'),

  /// Recorded, but cash was left over that the session does not account for.
  cashLeft('cash_left'),
  refused('refused');

  new(this.wire);

  final String wire;

  static SyncProblem parse(Object? wire) =>
      values.firstWhere((p) => p.wire == wire, orElse: () => refused);
}

/// A record made on this phone that the server has not settled yet.
final class LocalRecord {
  const new({
    required this.id,
    required this.centerId,
    required this.sessionId,
    required this.sessionTitle,
    required this.student,
    required this.method,
    required this.at,
    this.cash,
    this.problem,
    this.maybeSent = false,
  });

  /// Names the action on the server too, so sending it twice changes nothing.
  final String id;
  final String centerId;
  final String sessionId;
  final String sessionTitle;
  final StudentRow student;

  /// Name of an `AttendanceMethod`.
  final String method;
  final DateTime at;

  /// Taken at the door. With [SyncProblem.cashLeft] only what is left of it.
  final Money? cash;

  /// Null while it waits to be sent; otherwise somebody has to look at it.
  final SyncProblem? problem;

  /// The server may have it although no answer arrived.
  final bool maybeSent;
}

/// Working without internet (CLAUDE.md §10).
abstract interface class OfflineAttendance {
  /// Fires after every change of [records] and [offline].
  Stream<void> get changes;

  /// The signed-in user's, oldest first.
  List<LocalRecord> get records;

  /// The last request found no internet.
  bool get offline;

  /// Sends what waits. True when nothing waits any more.
  Future<bool> sync();

  /// Sends a record with a problem once more.
  Future<void> tryAgain(String id);

  /// Drops a record with a problem.
  void dismiss(String id);

  /// The app came to the front.
  void resumed();
}

/// For builds and phones that cannot keep data safely.
final class NoOfflineAttendance implements OfflineAttendance {
  const new();

  @override
  Stream<void> get changes => const Stream.empty();

  @override
  List<LocalRecord> get records => const [];

  @override
  bool get offline => false;

  @override
  Future<bool> sync() async => true;

  @override
  Future<void> tryAgain(String id) async {}

  @override
  void dismiss(String id) {}

  @override
  void resumed() {}
}
