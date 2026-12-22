import 'package:centers_app/core/json.dart';
import 'package:centers_app/core/money/money.dart';

/// Values match the database enum `payment_method`.
enum PaymentMethod {
  cash,
  wallet,
  bank,
  other;

  static PaymentMethod parse(Object? wire) => values.byName(wire! as String);
}

/// Values match the database enum `payment_kind`.
enum PaymentKind {
  payment('payment'),

  /// Recorded by mistake: the amount is due again.
  voided('void'),

  /// Money given back: the subscription stops.
  refund('refund');

  new(this.wire);

  final String wire;

  static PaymentKind parse(Object? wire) =>
      values.firstWhere((k) => k.wire == wire);
}

/// Values match the database enum `subscription_kind`.
enum SubscriptionKind {
  package('package'),
  sessionBundle('session_bundle'),
  monthly('monthly'),
  perSession('per_session');

  new(this.wire);

  final String wire;

  static SubscriptionKind parse(Object? wire) =>
      values.firstWhere((k) => k.wire == wire);
}

enum SubscriptionState {
  live('live'),
  upcoming('upcoming'),
  ended('ended'),
  usedUp('used_up'),
  cancelled('cancelled');

  new(this.wire);

  final String wire;

  static SubscriptionState parse(Object? wire) =>
      values.firstWhere((s) => s.wire == wire);
}

Money _money(Object? piasters) => Money.fromPiasters(piasters as int? ?? 0);

/// Dates are the center's calendar days, `yyyy-MM-dd`, so they compare as text.
String addDays(String date, int days) {
  final d = DateTime.parse('${date}T00:00Z');
  return DateTime.utc(
    d.year,
    d.month,
    d.day + days,
  ).toIso8601String().substring(0, 10);
}

/// The first day of the month [months] after the one of [date].
String monthStart(String date, [int months = 0]) {
  final d = DateTime.parse('${date}T00:00Z');
  return DateTime.utc(
    d.year,
    d.month + months,
  ).toIso8601String().substring(0, 10);
}

/// One subscription of a student, or a session he attended without paying.
final class Subscription {
  new fromJson(Json j)
    : id = j['id']! as String,
      kind = SubscriptionKind.parse(j['kind']),
      state = SubscriptionState.parse(j['state']),
      title = j['title'] as String? ?? '',
      subjectIds = [
        for (final id in j['subject_ids'] as List? ?? const []) id as String,
      ],
      packageId = j['package_id'] as String?,
      subjects = j['subjects'] as String?,
      startsOn = j['starts_on']! as String,
      endsOn = j['ends_on']! as String,
      sessionsTotal = j['sessions_total'] as int?,
      sessionsUsed = j['sessions_used'] as int? ?? 0,
      price = _money(j['price_piasters']),
      paid = _money(j['paid_piasters']),
      discount = _money(j['discount_piasters']),
      ending = j['ending'] as bool? ?? false,
      reason = j['reason'] as String?;

  final String id;
  final SubscriptionKind kind;
  final SubscriptionState state;

  /// The package, or the subject.
  final String title;
  final List<String> subjectIds;
  final String? packageId;

  /// What a package covers, in words.
  final String? subjects;
  final String startsOn;
  final String endsOn;
  final int? sessionsTotal;
  final int sessionsUsed;

  /// After the discount.
  final Money price;
  final Money paid;
  final Money discount;

  /// Few sessions or days left, by the center's own setting.
  final bool ending;

  /// Of the discount or the cancellation; staff only.
  final String? reason;

  Money get due =>
      state == SubscriptionState.cancelled ? Money.zero : price - paid;

  int? get sessionsLeft => switch (sessionsTotal) {
    final total? => total - sessionsUsed,
    null => null,
  };
}

/// What a student has and owes.
final class StudentAccount {
  new fromJson(Json j)
    : studentId = j['student_id']! as String,
      number = j['student_number']! as int,
      name = j['full_name']! as String,
      grade = j['grade'] as String?,
      archived = j['archived'] as bool? ?? false,
      today = j['today']! as String,
      enrolled = {
        for (final id in j['enrolled'] as List? ?? const []) id as String,
      },
      due = _money(j['due_piasters']),
      subscriptions = jsonList(j['subscriptions'], Subscription.fromJson);

  final String studentId;
  final int number;
  final String name;
  final String? grade;
  final bool archived;

  /// At the center.
  final String today;
  final Set<String> enrolled;
  final Money due;
  final List<Subscription> subscriptions;
}

/// A line of the receipts list.
final class ReceiptRow {
  new fromJson(Json j)
    : id = j['payment_id']! as String,
      year = j['receipt_year']! as int,
      seq = j['receipt_seq']! as int,
      number = j['receipt_number']! as String,
      kind = PaymentKind.parse(j['kind']),
      amount = _money(j['amount_piasters']),
      method = PaymentMethod.parse(j['method']),
      at = DateTime.parse(j['created_at']! as String),
      student = j['full_name']! as String,
      studentNumber = j['student_number']! as int,
      title = j['title'] as String? ?? '';

  final String id;
  final int year;
  final int seq;
  final String number;
  final PaymentKind kind;

  /// Negative for a void or a refund.
  final Money amount;
  final PaymentMethod method;
  final DateTime at;
  final String student;
  final int studentNumber;
  final String title;
}

/// Everything on one receipt.
final class Receipt {
  new fromJson(Json j)
    : id = j['id']! as String,
      number = j['receipt_number']! as String,
      kind = PaymentKind.parse(j['kind']),
      amount = _money(j['amount_piasters']),
      method = PaymentMethod.parse(j['method']),
      at = DateTime.parse(j['created_at']! as String),
      center = j['center']! as String,
      studentId = j['student_id']! as String,
      student = j['full_name']! as String,
      studentNumber = j['student_number']! as int,
      title = j['title'] as String? ?? '',
      subscriptionKind = SubscriptionKind.parse(j['subscription_kind']),
      startsOn = j['starts_on']! as String,
      endsOn = j['ends_on']! as String,
      sessionsTotal = j['sessions_total'] as int?,
      price = _money(j['price_piasters']),
      left = _money(j['left_piasters']),
      collector = j['collector'] as String?,
      reason = j['reason'] as String?,
      reverses = j['reverses'] as String?,
      returned = _money(j['returned_piasters']),
      cancelled = j['voided'] as bool? ?? false;

  final String id;
  final String number;
  final PaymentKind kind;
  final Money amount;
  final PaymentMethod method;
  final DateTime at;
  final String center;
  final String studentId;
  final String student;
  final int studentNumber;
  final String title;
  final SubscriptionKind subscriptionKind;
  final String startsOn;
  final String endsOn;
  final int? sessionsTotal;

  /// Of the subscription, after its discount.
  final Money price;

  /// Still due on the subscription right after this receipt.
  final Money left;

  /// Staff only.
  final String? collector;
  final String? reason;

  /// The receipt that this one takes back.
  final String? reverses;

  /// Taken back from this receipt later.
  final Money returned;
  final bool cancelled;

  /// What a refund can still give back.
  Money get refundable =>
      kind == PaymentKind.payment ? amount - returned : Money.zero;
}

/// A student who owes the center.
final class DueRow {
  new fromJson(Json j)
    : studentId = j['student_id']! as String,
      number = j['student_number']! as int,
      name = j['full_name']! as String,
      grade = j['grade'] as String?,
      due = _money(j['due_piasters']),
      items = j['items']! as int,
      since = j['since']! as String;

  final String studentId;
  final int number;
  final String name;
  final String? grade;
  final Money due;

  /// Subscriptions and sessions with something unpaid.
  final int items;
  final String since;
}

/// A subscription to renew.
final class RenewalRow {
  new fromJson(Json j)
    : id = j['subscription_id']! as String,
      studentId = j['student_id']! as String,
      number = j['student_number']! as int,
      name = j['full_name']! as String,
      title = j['title'] as String? ?? '',
      endsOn = j['ends_on']! as String,
      sessionsLeft = j['sessions_left'] as int?,
      ended = j['ended']! as bool;

  final String id;
  final String studentId;
  final int number;
  final String name;
  final String title;
  final String endsOn;
  final int? sessionsLeft;
  final bool ended;
}
