import 'package:centers_app/core/json.dart';
import 'package:centers_app/core/money/money.dart';
import 'package:centers_app/features/payments/domain/payment_models.dart';

Money _money(Json j, String key) => Money.fromPiasters(j[key]! as int);

/// What the center sees of the money in a [Figures]; a teacher gets none of it.
typedef CenterFigures = ({
  Money collected,
  Money center,
  Money pending,
  Money unpaid,
});

/// The figures of a period, for one subject or for all of them.
final class Figures {
  new fromJson(Json j)
    : packageStudents = j['package_students']! as int,
      subscriptionStudents = j['subscription_students']! as int,
      perSessionStudents = j['per_session_students']! as int,
      present = j['present']! as int,
      teacher = _money(j, 'teacher'),
      full = j['collected'] == null
          ? null
          : (
              collected: _money(j, 'collected'),
              center: _money(j, 'center'),
              pending: _money(j, 'pending'),
              unpaid: _money(j, 'unpaid'),
            );

  final int packageStudents;
  final int subscriptionStudents;
  final int perSessionStudents;

  /// How many times students attended.
  final int present;

  /// The teacher's share.
  final Money teacher;

  /// Null when the teacher himself is looking.
  final CenterFigures? full;
}

/// "احسبلي": one teacher in one center for a period.
final class CalcReport {
  new fromJson(Json j)
    : center = j['center']! as String,
      teacher = j['teacher_name']! as String,
      from = j['from']! as String,
      to = j['to']! as String,
      closed = j['closed']! as bool,
      total = Figures.fromJson(j['total']! as Json),
      subjects = jsonList(
        j['subjects'],
        (s) => (title: s['title']! as String, figures: Figures.fromJson(s)),
      ),
      paidOut = _money(j, 'paid_out'),
      balance = _money(j, 'balance'),
      waiting = j['waiting']! as bool;

  final String center;
  final String teacher;

  /// First and last day, `yyyy-MM-dd`.
  final String from;
  final String to;

  /// The month is closed: these figures never change again.
  final bool closed;
  final Figures total;
  final List<({String title, Figures figures})> subjects;

  /// What he took during the period.
  final Money paidOut;

  /// What he is owed today, whatever the period. Below zero he owes the center.
  final Money balance;

  /// Some money waits for his share to be agreed.
  final bool waiting;
}

/// One teacher in the center's month, or one center in the teacher's.
final class DuesLine {
  new fromJson(Json j)
    : id = j['id']! as String,
      name = j['name']! as String,
      left = j['left']! as bool,
      dues = _money(j, 'dues'),
      paid = _money(j, 'paid'),
      balance = _money(j, 'balance'),
      waiting = (j['waiting'] as bool?) ?? (j['pending']! as int) > 0;

  final String id;
  final String name;

  /// He no longer works there.
  final bool left;
  final Money dues;
  final Money paid;
  final Money balance;
  final bool waiting;
}

/// The month of the whole center.
final class CenterMonth {
  new fromJson(Json j)
    : closed = j['closed']! as bool,
      toClose = j['to_close'] as String?,
      collected = _money(j, 'collected'),
      teachersShare = _money(j, 'teachers_share'),
      centerShare = _money(j, 'center_share'),
      pending = _money(j, 'pending'),
      paidOut = _money(j, 'paid_out'),
      owed = _money(j, 'owed'),
      teachers = jsonList(j['teachers'], DuesLine.fromJson);

  final bool closed;

  /// First day of the oldest finished month that is still open.
  final String? toClose;
  final Money collected;
  final Money teachersShare;
  final Money centerShare;
  final Money pending;
  final Money paidOut;

  /// What all teachers are owed today.
  final Money owed;
  final List<DuesLine> teachers;
}

/// The teacher's month in all his centers.
final class MyDues {
  new fromJson(Json j)
    : dues = _money(j, 'dues'),
      paid = _money(j, 'paid'),
      balance = _money(j, 'balance'),
      centers = jsonList(j['centers'], DuesLine.fromJson);

  final Money dues;
  final Money paid;
  final Money balance;
  final List<DuesLine> centers;
}

final class Payout {
  new fromJson(Json j)
    : id = j['id']! as int,
      paidOn = j['paid_on']! as String,
      amount = _money(j, 'amount_piasters'),
      method = PaymentMethod.parse(j['method']),
      note = j['note'] as String?,
      paidBy = j['paid_by'] as String?,
      undoneReason = j['undone_reason'] as String?;

  final int id;
  final String paidOn;
  final Money amount;
  final PaymentMethod method;
  final String? note;

  /// Hidden from the teacher.
  final String? paidBy;

  /// Set when it was recorded by mistake and given back.
  final String? undoneReason;
}
