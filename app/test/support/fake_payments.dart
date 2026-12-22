import 'package:centers_app/core/error/failure.dart';
import 'package:centers_app/core/json.dart';
import 'package:centers_app/core/money/money.dart';
import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/features/payments/domain/payment_models.dart';
import 'package:centers_app/features/payments/domain/payment_repository.dart';
import 'package:centers_app/features/payments/domain/sale.dart';

/// Money in memory. Records every change and search in [calls], and every
/// request id in [requests].
class FakePayments implements PaymentRepository, ReceiptOutput {
  final calls = <String>[];
  final requests = <String>[];
  final papers = <ReceiptPaper>[];
  Failure? failNext;
  bool empty = false;

  Json accountJson = {
    'student_id': 'st0',
    'student_number': 1001,
    'full_name': 'طالب 1001',
    'grade': 'تالتة ثانوي',
    'today': '2026-12-22',
    'enrolled': ['sub1'],
    'due_piasters': 25000,
    'subscriptions': [
      door('d2', '2026-12-19'),
      door('d1', '2026-12-12'),
      {
        ...subscription('m1', 'monthly', '2026-12-01', '2026-12-31'),
        'paid_piasters': 15000,
        'ending': true,
      },
      {
        ...subscription('b1', 'session_bundle', '2026-11-01', '2026-11-30'),
        'state': 'used_up',
        'sessions_total': 4,
        'sessions_used': 4,
      },
    ],
  };

  static Json subscription(String id, String kind, String from, String to) => {
    'id': id,
    'kind': kind,
    'state': 'live',
    'title': 'فيزياء · تالتة ثانوي',
    'subject_ids': ['sub1'],
    'starts_on': from,
    'ends_on': to,
    'price_piasters': 30000,
    'paid_piasters': 30000,
  };

  static Json door(String id, String date) => {
    ...subscription(id, 'per_session', date, date),
    'state': 'used_up',
    'sessions_total': 1,
    'sessions_used': 1,
    'price_piasters': 5000,
    'paid_piasters': 0,
  };

  static Json receipt(String id, {String kind = 'payment'}) => {
    'id': id,
    'receipt_number': '2026-${id.substring(1)}',
    'kind': kind,
    'amount_piasters': kind == 'payment' ? 20000 : -20000,
    'method': 'cash',
    'created_at': '2026-12-22T14:05:00Z',
    'center': 'سنتر النور',
    'student_id': 'st0',
    'student_number': 1001,
    'full_name': 'طالب 1001',
    'title': 'فيزياء · تالتة ثانوي',
    'subscription_kind': 'session_bundle',
    'starts_on': '2026-12-22',
    'ends_on': '2027-01-20',
    'sessions_total': 4,
    'price_piasters': 30000,
    'left_piasters': 10000,
    'collector': 'منى',
  };

  late Json Function(String id) receiptJson = receipt;

  Future<Result<T>> _change<T>(String call, T value) async {
    calls.add(call);
    final failure = failNext;
    failNext = null;
    return failure == null ? Ok(value) : Err(failure);
  }

  @override
  Future<Result<StudentAccount>> account(String? studentId) async =>
      Ok(StudentAccount.fromJson(accountJson));

  @override
  Future<Result<String?>> sell(
    String studentId,
    SaleItem item, {
    required String startsOn,
    required String requestId,
    Money discount = Money.zero,
    String? discountReason,
    Money paid = Money.zero,
    PaymentMethod method = PaymentMethod.cash,
  }) {
    requests.add(requestId);
    return _change(
      'sell $studentId ${item.priceId ?? item.packageVersionId} $startsOn '
      '-${discount.piasters} $discountReason ${paid.piasters} ${method.name}',
      paid.isZero ? null : 'p7',
    );
  }

  @override
  Future<Result<List<String>>> collect(
    String studentId,
    Money amount,
    PaymentMethod method, {
    required String requestId,
    String? subscriptionId,
  }) {
    requests.add(requestId);
    return _change(
      'collect $studentId $subscriptionId ${amount.piasters} ${method.name}',
      ['p7', 'p8'],
    );
  }

  @override
  Future<Result<String>> voidPayment(
    String id,
    String reason, {
    required String requestId,
  }) => _change('void $id $reason', 'p9');

  @override
  Future<Result<String>> refund(
    String id,
    Money amount,
    PaymentMethod method,
    String reason, {
    required String requestId,
  }) => _change('refund $id ${amount.piasters} ${method.name} $reason', 'p9');

  @override
  Future<Result<void>> cancelSubscription(String id, String reason) =>
      _change('cancel $id $reason', null);

  @override
  Future<Result<List<Receipt>>> receipts(List<String> ids) async =>
      Ok([for (final id in ids) Receipt.fromJson(receiptJson(id))]);

  @override
  Future<Result<List<ReceiptRow>>> receiptList({
    String? studentId,
    String? number,
    String? date,
    ReceiptRow? after,
  }) => _change('receipts $studentId $number $date ${after?.seq}', [
    if (!empty)
      for (var i = (after?.seq ?? 61) - 1; i > (after == null ? 10 : 0); i--)
        ReceiptRow.fromJson({
          ...receipt('p$i', kind: i == 59 ? 'refund' : 'payment'),
          'payment_id': 'p$i',
          'receipt_year': 2026,
          'receipt_seq': i,
        }),
  ]);

  @override
  Future<Result<List<DueRow>>> dues({String? subjectId, DueRow? after}) =>
      _change('dues $subjectId', [
        if (!empty)
          DueRow.fromJson(const {
            'student_id': 'st0',
            'student_number': 1001,
            'full_name': 'طالب 1001',
            'due_piasters': 25000,
            'items': 3,
            'since': '2026-12-01',
          }),
      ]);

  @override
  Future<Result<List<RenewalRow>>> renewals({
    String? subjectId,
    RenewalRow? after,
  }) => _change('renewals $subjectId', [
    if (!empty) ...[
      for (final (id, ends, left, ended) in [
        ('b1', '2026-11-30', 0, true),
        ('m1', '2026-12-31', null, false),
        ('b2', '2026-12-30', 2, false),
      ])
        RenewalRow.fromJson({
          'subscription_id': id,
          'student_id': 'st0',
          'student_number': 1001,
          'full_name': 'طالب 1001',
          'title': 'فيزياء · تالتة ثانوي',
          'ends_on': ends,
          'sessions_left': left,
          'ended': ended,
        }),
    ],
  ]);

  @override
  Future<void> send(ReceiptPaper paper, {required bool share}) async {
    papers.add(paper);
    calls.add(share ? 'share' : 'print');
  }
}
