import 'package:centers_app/core/json.dart';
import 'package:centers_app/core/money/money.dart';
import 'package:centers_app/features/students/domain/student_models.dart';

enum SessionStatus {
  scheduled,
  closed,
  cancelled;

  static SessionStatus parse(Object? wire) =>
      values.firstWhere((s) => s.name == wire);
}

/// A mark that was taken back counts as no mark.
enum AttendanceStatus {
  present,
  absent,
  excused;

  static AttendanceStatus? parse(Object? wire) =>
      values.where((s) => s.name == wire).firstOrNull;
}

/// How the student was found. Values match `attendance_method`.
enum AttendanceMethod { scan, typed, manual }

/// One session: a line of the day, or the head of its sheet.
final class ClassSession {
  new fromJson(Json j)
    : id = j['session_id']! as String,
      subject = j['subject']! as String,
      grade = j['grade'] as String?,
      group = j['group_name'] as String?,
      teacher = j['teacher'] as String?,
      startsAt = DateTime.parse(j['starts_at']! as String),
      endsAt = DateTime.parse(j['ends_at']! as String),
      date = j['business_date']! as String,
      status = SessionStatus.parse(j['status']),
      canRecord = j['can_record']! as bool;

  final String id;
  final String subject;
  final String? grade;
  final String? group;
  final String? teacher;
  final DateTime startsAt;
  final DateTime endsAt;

  /// `yyyy-MM-dd`, center time.
  final String date;
  final SessionStatus status;
  final bool canRecord;

  String get title => [subject, ?grade, ?group].join(' · ');
}

final class DaySession {
  new fromJson(Json j)
    : session = ClassSession.fromJson(j),
      expected = j['expected']! as int,
      present = j['present']! as int,
      absent = j['absent']! as int;

  final ClassSession session;
  final int expected;
  final int present;
  final int absent;
}

final class SheetStudent {
  new fromJson(Json j)
    : student = StudentRow.fromJson(j),
      status = AttendanceStatus.parse(j['status']),
      at = switch (j['at']) {
        final String at => DateTime.parse(at),
        _ => null,
      },
      otherGroup = j['other_group'] as bool? ?? false,
      expected = j['expected']! as bool,
      mine = j['mine'] as bool? ?? false,
      unpaid = switch (j['unpaid_piasters']) {
        final int due => Money.fromPiasters(due),
        _ => null,
      },
      subscriptionId = j['subscription_id'] as String?,
      waiting = j['waiting'] as bool? ?? false;

  final StudentRow student;

  /// Null: nothing recorded yet.
  final AttendanceStatus? status;
  final DateTime? at;
  final bool otherGroup;

  /// He belongs to this session, so leaving him out makes him absent.
  final bool expected;

  /// The user recorded him a moment ago and may still take it back.
  final bool mine;

  /// Left to pay on what covered this session; only for who may collect.
  final Money? unpaid;
  final String? subscriptionId;

  /// Recorded on this phone and not sent yet.
  final bool waiting;
}

final class SessionSheet {
  new fromJson(Json j)
    : session = ClassSession.fromJson(j),
      subjectId = j['subject_id']! as String,
      groupId = j['group_id'] as String?,
      canEdit = j['can_edit']! as bool,
      students = jsonList(j['students'], SheetStudent.fromJson);

  final ClassSession session;
  final String subjectId;
  final String? groupId;

  /// May correct anybody's record, also after the session was closed.
  final bool canEdit;
  final List<SheetStudent> students;

  bool get open =>
      session.canRecord && session.status == SessionStatus.scheduled;

  int count(AttendanceStatus? status) =>
      students.where((s) => s.status == status).length;

  /// Who becomes absent when the session is closed now.
  int get missing =>
      students.where((s) => s.expected && s.status == null).length;
}

enum RecordResult {
  recorded('recorded'),
  already('already'),
  mustPay('must_pay'),
  noSubscription('no_subscription'),
  notInSubject('not_in_subject'),
  notFound('not_found'),

  /// Working without internet, and not among the students the phone knows.
  notOnPhone('not_on_phone');

  new(this.wire);

  final String wire;

  static RecordResult parse(Object? wire) =>
      values.firstWhere((r) => r.wire == wire);
}

/// The server's answer to one scan. A teacher gets no money and no
/// subscription details.
final class RecordOutcome {
  new fromJson(Json j)
    : result = RecordResult.parse(j['result']),
      student = switch (j['student']) {
        final Json s => StudentRow.fromJson(s),
        _ => null,
      },
      at = switch (j['at']) {
        final String at => DateTime.parse(at),
        _ => null,
      },
      otherGroup = j['other_group'] as bool? ?? false,
      perSession = j['coverage'] == 'per_session',
      subscribed = switch (j['coverage']) {
        'package' || 'monthly' || 'session_bundle' => true,
        _ => false,
      },
      sessionsLeft = j['sessions_left'] as int?,
      endsOn = j['ends_on'] as String?,
      ending = j['ending'] as bool? ?? false,
      price = _money(j['price_piasters']),
      due = _money(j['due_piasters']),
      receipt = j['receipt_number'] as String?,
      waiting = j['waiting'] as bool? ?? false,
      cash = _money(j['cash_piasters']);

  static Money? _money(Object? piasters) =>
      piasters is int ? Money.fromPiasters(piasters) : null;

  final RecordResult result;
  final StudentRow? student;
  final DateTime? at;
  final bool otherGroup;
  final bool perSession;
  final bool subscribed;
  final int? sessionsLeft;
  final String? endsOn;

  /// Few sessions or days left, by the center's own setting.
  final bool ending;

  /// Asked for when [result] is [RecordResult.mustPay].
  final Money? price;

  /// Everything the student owes the center.
  final Money? due;
  final String? receipt;

  /// Recorded on this phone; the server has not confirmed it.
  final bool waiting;

  /// Taken at the door, and [waiting] for its receipt.
  final Money? cash;
}

/// Who was scanned, typed or tapped.
sealed class RecordTarget {
  const new();
}

final class ByCard extends RecordTarget {
  const new(this.code);

  final String code;
}

final class ByNumber extends RecordTarget {
  const new(this.number);

  final int number;
}

final class ById extends RecordTarget {
  const new(this.id, {this.method = AttendanceMethod.manual});

  final String id;
  final AttendanceMethod method;
}

/// What to do about a session that is not paid for.
enum Unpaid {
  /// Only say how much.
  ask,

  /// Let him in; the price becomes his debt.
  letIn,

  /// He paid in cash just now.
  paidCash,
}

typedef AttendanceCounts = ({int present, int absent, int excused});

AttendanceCounts _counts(Json j) => (
  present: j['present']! as int,
  absent: j['absent']! as int,
  excused: j['excused']! as int,
);

/// One line of the subject sheet or of the absence list.
final class StudentTotals {
  new fromJson(Json j) : student = StudentRow.fromJson(j), counts = _counts(j);

  final StudentRow student;
  final AttendanceCounts counts;
}

/// One month of one student.
final class StudentMonth {
  new fromJson(Json j)
    : subjects = jsonList(
        j['subjects'],
        (s) => (name: s['subject']! as String, counts: _counts(s)),
      ),
      rows = jsonList(
        j['rows'],
        (r) => (
          startsAt: DateTime.parse(r['starts_at']! as String),
          subject: r['subject']! as String,
          status: AttendanceStatus.parse(r['status'])!,
        ),
      );

  final List<({String name, AttendanceCounts counts})> subjects;
  final List<({DateTime startsAt, String subject, AttendanceStatus status})>
  rows;
}

/// A calendar month at the center.
extension type const Month._(({int year, int month}) _m) {
  factory(int year, int month) {
    final d = DateTime.utc(year, month);
    return Month._((year: d.year, month: d.month));
  }

  /// From `yyyy-MM-dd`.
  factory of(String date) =>
      Month(int.parse(date.substring(0, 4)), int.parse(date.substring(5, 7)));

  Month plus(int months) => Month(_m.year, _m.month + months);

  DateTime get start => DateTime.utc(_m.year, _m.month);

  String get first => start.toIso8601String().substring(0, 10);

  String get last =>
      DateTime.utc(_m.year, _m.month + 1, 0).toIso8601String().substring(0, 10);
}
