import 'package:centers_app/core/json.dart';
import 'package:centers_app/core/money/money.dart';
import 'package:centers_app/features/payments/domain/payment_models.dart';

/// Values are the server's words for the state of an invoice.
enum InvoiceState {
  issued,
  overdue,
  paid;

  static InvoiceState parse(Object? wire) => values.byName(wire! as String);
}

Money _money(Json j, String key) => Money.fromPiasters(j[key]! as int);

/// What a center still owes the platform.
final class BillingDue {
  new fromJson(Json j)
    : due = _money(j, 'due_piasters'),
      dueOn = j['due_on'] as String?,
      overdue = j['overdue']! as bool,
      lockOn = j['lock_on'] as String?;

  final Money due;
  final String? dueOn;
  final bool overdue;

  /// From the day after this one the platform may lock the center.
  final String? lockOn;
}

/// `count` subscriptions at one price: those after the first `above`.
typedef BillTier = ({int above, Money unit, int count});

List<BillTier> _tiers(Object? value) => jsonList(
  value,
  (t) => (
    above: t['above']! as int,
    unit: _money(t, 'unit_piasters'),
    count: t['count']! as int,
  ),
);

/// How an amount came about, for the running month and for an invoice.
final class Bill {
  new fromJson(Json j)
    : plan = j['plan']! as String,
      tiers = _tiers(j['tiers']),
      subscriptions = _money(j, 'subscriptions_piasters'),
      whatsappCount = j['whatsapp_count']! as int,
      whatsapp = _money(j, 'whatsapp_piasters'),
      aiCalls = _money(j, 'ai_piasters'),
      discountBp = j['discount_bp']! as int,
      discount = _money(j, 'discount_piasters'),
      total = _money(j, 'total_piasters');

  final String plan;
  final List<BillTier> tiers;
  final Money subscriptions;
  final int whatsappCount;
  final Money whatsapp;
  final Money aiCalls;
  final int discountBp;
  final Money discount;
  final Money total;
}

/// The month that is still running.
final class BillingMonth {
  new fromJson(Json j)
    : month = j['month']! as String,
      count = j['subscriptions']! as int,
      issueDay = j['issue_day']! as int,
      due = BillingDue.fromJson(j['due']! as Json),
      bill = switch (j['bill']) {
        final Json bill => Bill.fromJson(bill),
        _ => null,
      };

  final String month;
  final int count;

  /// Day of the next month on which the invoice is issued.
  final int issueDay;
  final BillingDue due;

  /// Null while the platform has not set a plan for the center.
  final Bill? bill;
}

final class InvoiceRow {
  new fromJson(Json j)
    : id = j['id']! as String,
      center = j['center_name'] as String?,
      month = j['month']! as String,
      number = j['seq']! as int,
      count = j['subscriptions']! as int,
      total = _money(j, 'total_piasters'),
      paid = _money(j, 'paid_piasters'),
      dueOn = j['due_on']! as String,
      state = InvoiceState.parse(j['state']);

  final String id;

  /// Only for the admin.
  final String? center;
  final String month;
  final int number;
  final int count;
  final Money total;
  final Money paid;
  final String dueOn;
  final InvoiceState state;
}

final class InvoicePayment {
  new fromJson(Json j)
    : id = j['id']! as String,
      receipt = j['receipt']! as int,
      amount = _money(j, 'amount_piasters'),
      method = PaymentMethod.parse(j['method']),
      note = j['note'] as String?,
      at = DateTime.parse(j['at']! as String),
      undone = j['undone']! as bool;

  final String id;
  final int receipt;

  /// Negative when it takes an earlier payment back.
  final Money amount;
  final PaymentMethod method;
  final String? note;
  final DateTime at;
  final bool undone;
}

final class Invoice {
  new fromJson(Json j)
    : id = j['id']! as String,
      number = j['seq']! as int,
      month = j['month']! as String,
      centerId = j['center_id']! as String,
      center = j['center']! as String,
      code = j['code']! as String,
      suspended = j['suspended']! as bool,
      state = InvoiceState.parse(j['state']),
      issuedAt = DateTime.parse(j['issued_at']! as String),
      dueOn = j['due_on']! as String,
      firstDueOn = j['first_due_on']! as String,
      extension = j['extension'] as String?,
      lockOn = j['lock_on']! as String,
      count = j['subscriptions']! as int,
      bill = Bill.fromJson(j),
      paid = _money(j, 'paid_piasters'),
      subjects = jsonList(
        j['subjects'],
        (s) => (
          name: s['name']! as String,
          grade: s['grade'] as String?,
          count: s['count']! as int,
        ),
      ),
      payments = jsonList(j['payments'], InvoicePayment.fromJson);

  final String id;
  final int number;
  final String month;
  final String centerId;
  final String center;
  final String code;
  final bool suspended;
  final InvoiceState state;
  final DateTime issuedAt;
  final String dueOn;

  /// The due day when it was issued; [extension] says why it moved.
  final String firstDueOn;
  final String? extension;
  final String lockOn;
  final int count;
  final Bill bill;
  final Money paid;
  final List<({String name, String? grade, int count})> subjects;
  final List<InvoicePayment> payments;

  Money get left => bill.total - paid;
}
