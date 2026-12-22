import 'package:centers_app/core/json.dart';
import 'package:centers_app/core/money/money.dart';
import 'package:centers_app/core/result/result.dart';

Money _money(Object? piasters) =>
    Money.fromPiasters((piasters as num? ?? 0).toInt());

int _count(Object? n) => (n as num? ?? 0).toInt();

/// Two amounts of a day, or of a month when the period is long.
typedef DayPair = ({String day, int first, int second});

typedef Attendance = ({String name, int present, int absent});

/// Share of the expected students who came; null when nobody was expected.
double? attendanceRate(int present, int absent) =>
    present + absent == 0 ? null : present * 100 / (present + absent);

/// The owner's and staff's figures. A part is null when the signed-in person
/// may not see it.
class CenterDashboard {
  new fromJson(Json j)
    : byMonth = j['by_month'] == true,
      now = switch (j['now']) {
        final Json n => (
          students: _count(n['students']),
          teachers: _count(n['teachers']),
          subjects: _count(n['subjects']),
          subscriptions: _count(n['subscriptions']),
        ),
        _ => null,
      },
      renewals = j['renewals'] as int?,
      attendance = switch (j['attendance']) {
        final Json a => (
          sessions: _count(a['sessions']),
          present: _count(a['present']),
          absent: _count(a['absent']),
          days: jsonList(
            a['days'],
            (d) => (
              day: d['day']! as String,
              first: _count(d['present']),
              second: _count(d['absent']),
            ),
          ),
          subjects: jsonList(
            a['subjects'],
            (s) => (
              name: s['name']! as String,
              present: _count(s['present']),
              absent: _count(s['absent']),
            ),
          ),
        ),
        _ => null,
      },
      fresh = switch (j['new']) {
        final Json n => (
          students: _count(n['students']),
          subscriptions: _count(n['subscriptions']),
        ),
        _ => null,
      },
      money = switch (j['money']) {
        final Json m => (
          income: _money(m['income']),
          expenses: _money(m['expenses']),
          payouts: _money(m['payouts']),
          difference: _money(m['difference']),
          days: jsonList(
            m['days'],
            (d) => (
              day: d['day']! as String,
              first: _count(d['income']),
              second: _count(d['spent']),
            ),
          ),
        ),
        _ => null,
      },
      dues = switch (j['dues']) {
        final Json d => (
          owed: _money(d['owed']),
          teachers: _count(d['teachers']),
          waiting: _count(d['waiting']),
        ),
        _ => null,
      },
      lockouts = _count(j['lockouts']),
      saved = savedAt(j);

  /// The days of the charts are months.
  final bool byMonth;
  final ({int students, int teachers, int subjects, int subscriptions})? now;

  /// Subscriptions about to end; 100 means "100 or more".
  final int? renewals;
  final ({
    int sessions,
    int present,
    int absent,
    List<DayPair> days,
    List<Attendance> subjects,
  })?
  attendance;

  /// New in the period.
  final ({int students, int subscriptions})? fresh;

  /// The amounts of the days are piasters.
  final ({
    Money income,
    Money expenses,
    Money payouts,
    Money difference,
    List<DayPair> days,
  })?
  money;
  final ({Money owed, int teachers, int waiting})? dues;

  /// Logins locked this week after wrong passwords; only the owner sees it.
  final int lockouts;

  /// Set when this is the answer kept on the phone.
  final DateTime? saved;
}

class TeacherDashboard {
  new fromJson(Json j)
    : students = _count(j['students']),
      today = jsonList(
        j['today'],
        (s) => (
          id: s['id']! as String,
          centerId: s['center_id']! as String,
          center: s['center']! as String,
          subject: s['subject']! as String,
          group: s['group'] as String?,
          startsAt: DateTime.parse(s['starts_at']! as String),
          cancelled: s['status'] == 'cancelled',
          expected: _count(s['expected']),
          present: _count(s['present']),
        ),
      ),
      subjects = jsonList(
        j['subjects'],
        (s) => (
          subject: s['subject']! as String,
          center: s['center']! as String,
          students: _count(s['students']),
          present: _count(s['present']),
          absent: _count(s['absent']),
        ),
      ),
      exams = jsonList(
        j['exams'],
        (e) => (
          id: e['id']! as String,
          title: e['title']! as String,
          subject: e['subject']! as String,
          center: e['center']! as String,
          max: e['max_score']! as num,
          published: e['published'] == true,
          graded: _count(e['graded']),
          average: e['average'] as num?,
        ),
      ),
      monthDues = _money((j['dues'] as Json?)?['month']),
      balance = _money((j['dues'] as Json?)?['balance']),
      saved = savedAt(j);

  /// Different students over all his subjects.
  final int students;
  final List<
    ({
      String id,
      String centerId,
      String center,
      String subject,
      String? group,
      DateTime startsAt,
      bool cancelled,
      int expected,
      int present,
    })
  >
  today;

  /// Attendance of the last 30 days.
  final List<
    ({String subject, String center, int students, int present, int absent})
  >
  subjects;

  /// The last three.
  final List<
    ({
      String id,
      String title,
      String subject,
      String center,
      num max,
      bool published,
      int graded,
      num? average,
    })
  >
  exams;
  final Money monthDues;
  final Money balance;
  final DateTime? saved;
}

/// The kept answer at once, then the fresh one.
abstract interface class DashboardRepository {
  Stream<Result<CenterDashboard>> center(String from, String to);
  Stream<Result<TeacherDashboard>> teacher();
}
