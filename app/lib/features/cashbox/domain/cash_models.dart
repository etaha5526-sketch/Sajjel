import 'package:centers_app/core/json.dart';
import 'package:centers_app/core/money/money.dart';
import 'package:centers_app/features/payments/domain/payment_models.dart';

Money _money(Object? piasters) =>
    Money.fromPiasters((piasters as num? ?? 0).toInt());

/// Values match the database enum `cashbox_kind`.
enum CashKind {
  payment('payment'),
  income('income'),
  expense('expense'),
  payout('teacher_payout'),

  /// Cash the owner puts in or takes out; neither income nor expense.
  transfer('transfer');

  new(this.wire);

  final String wire;

  static CashKind parse(Object? wire) =>
      values.firstWhere((k) => k.wire == wire);
}

/// What a person can record by hand.
enum CashType {
  expense('expense'),
  income('income'),
  putIn('put_in'),
  takeOut('take_out');

  new(this.wire);

  final String wire;

  /// Moves cash only: no name and no other way of paying.
  bool get isTransfer => this == putIn || this == takeOut;
}

/// Cash since the last close, and what should be in the drawer.
class CashDrawer {
  new fromJson(Json json)
    : opening = _money(json['opening']),
      cashIn = _money(json['cash_in']),
      cashOut = _money(json['cash_out']),
      putIn = _money(json['put_in']),
      takenOut = _money(json['taken_out']),
      electronic = _money(json['electronic']),
      expected = _money(json['expected']);

  final Money opening;
  final Money cashIn;
  final Money cashOut;
  final Money putIn;
  final Money takenOut;
  final Money electronic;
  final Money expected;
}

/// Days are `yyyy-MM-dd`.
class CashToday {
  new fromJson(Json json)
    : drawer = CashDrawer.fromJson(json),
      today = json['today']! as String,
      closedOn = json['closed_on'] as String?,
      openFrom = json['open_from']! as String,
      waitingFrom = json['waiting_from'] as String?,
      categories = {
        for (final e in (json['categories'] as Json? ?? const {}).entries)
          CashKind.parse(e.key): [
            for (final name in e.value! as List) name as String,
          ],
      };

  final CashDrawer drawer;
  final String today;

  /// The last closed day.
  final String? closedOn;

  /// The first day a new entry may carry.
  final String openFrom;

  /// The first earlier day with money that was never closed.
  final String? waitingFrom;

  /// Names used before.
  final Map<CashKind, List<String>> categories;

  bool get todayClosed => closedOn == today;
}

class CashEntry {
  new fromJson(Json json)
    : id = json['id']! as int,
      day = json['day']! as String,
      kind = CashKind.parse(json['kind']),
      method = PaymentMethod.parse(json['method']),
      amount = _money(json['amount_piasters']),
      category = json['category'] as String?,
      note = json['note'] as String?,
      receipt = json['receipt_number'] as String?,
      student = json['student'] as String?,
      teacher = json['teacher'] as String?,
      staff = json['staff'] as String?,
      mine = json['mine'] == true,
      undoes = json['undoes'] == true,
      undoneReason = json['undone_reason'] as String?;

  final int id;
  final String day;
  final CashKind kind;
  final PaymentMethod method;

  /// Below zero when money went out.
  final Money amount;
  final String? category;
  final String? note;
  final String? receipt;
  final String? student;
  final String? teacher;
  final String? staff;
  final bool mine;

  /// It takes an earlier entry back.
  final bool undoes;
  final String? undoneReason;

  /// Payments and payouts are undone where they were made.
  bool get canUndo =>
      kind != CashKind.payment &&
      kind != CashKind.payout &&
      !undoes &&
      undoneReason == null;
}

typedef Reopening = ({String reason, String by, Money counted, Money expected});

class ClosedDay {
  new fromJson(Json json)
    : day = json['day']! as String,
      from = json['from_day'] as String? ?? json['day']! as String,
      opening = _money(json['opening']),
      expected = _money(json['expected']),
      counted = _money(json['counted']),
      electronic = _money(json['electronic']),
      note = json['note'] as String?,
      closedBy = json['closed_by'] as String? ?? '',
      last = json['last'] == true,
      reopened = jsonList(
        json['reopened'],
        (r) => (
          reason: r['reason']! as String,
          by: r['by'] as String? ?? '',
          counted: _money(r['counted']),
          expected: _money(r['expected']),
        ),
      );

  final String day;

  /// Earlier than [day] when some evenings were not closed.
  final String from;
  final Money opening;
  final Money expected;
  final Money counted;
  final Money electronic;
  final String? note;
  final String closedBy;

  /// Only the last close can be opened again.
  final bool last;
  final List<Reopening> reopened;

  Money get difference => counted - expected;
}

typedef CashLine = ({String day, Money income, Money expenses});
typedef CashFlow = ({Money moneyIn, Money moneyOut});

class CashReport {
  new fromJson(Json json)
    : collected = _money(json['collected']),
      returned = _money(json['returned']),
      otherIncome = _money(json['other_income']),
      expenses = _money(json['expenses']),
      payouts = _money(json['payouts']),
      net = _money(json['net']),
      putIn = _money(json['put_in']),
      takenOut = _money(json['taken_out']),
      difference = _money(json['difference']),
      byMonth = json['by_month'] == true,
      days = jsonList(
        json['days'],
        (d) => (
          day: d['day']! as String,
          income: _money(d['income']),
          expenses: _money(d['expenses']),
        ),
      ),
      methods = {
        for (final m in json['methods'] as List? ?? const [])
          PaymentMethod.parse((m as Json)['method']): (
            moneyIn: _money(m['in']),
            moneyOut: _money(m['out']),
          ),
      },
      categories = jsonList(
        json['categories'],
        (c) => (
          kind: CashKind.parse(c['kind']),
          name: c['name']! as String,
          amount: _money(c['amount']),
        ),
      ),
      staff = jsonList(
        json['staff'],
        (s) => (
          name: s['name'] as String? ?? '',
          moneyIn: _money(s['in']),
          moneyOut: _money(s['out']),
        ),
      );

  final Money collected;

  /// Voided and refunded payments.
  final Money returned;
  final Money otherIncome;
  final Money expenses;
  final Money payouts;
  final Money net;
  final Money putIn;
  final Money takenOut;

  /// Counted minus expected, over the closes of the period.
  final Money difference;

  /// [days] holds months: the period is long.
  final bool byMonth;
  final List<CashLine> days;
  final Map<PaymentMethod, CashFlow> methods;
  final List<({CashKind kind, String name, Money amount})> categories;
  final List<({String name, Money moneyIn, Money moneyOut})> staff;
}
