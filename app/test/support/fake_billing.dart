import 'package:centers_app/core/error/failure.dart';
import 'package:centers_app/core/json.dart';
import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/features/billing/domain/billing_models.dart';
import 'package:centers_app/features/billing/domain/billing_repository.dart';

/// An invoice of 1,200 subscriptions, partly paid. The amounts agree.
Json invoiceJson({
  String state = 'overdue',
  int paid = 500000,
  bool undone = false,
  String? extension,
}) => {
  'id': 'i1',
  'seq': 7,
  'month': '2026-11-01',
  'center_id': 'c1',
  'center': 'سنتر النور',
  'code': 'noor',
  'suspended': false,
  'state': state,
  'issued_at': '2026-12-05T02:07:00Z',
  'due_on': '2026-12-15',
  'lock_on': '2026-12-29',
  'first_due_on': '2026-12-15',
  'extension': extension,
  'plan': 'أساسية',
  'subscriptions': 1200,
  'subscriptions_piasters': 1160000,
  'tiers': [
    {'above': 0, 'unit_piasters': 1000, 'count': 1000},
    {'above': 1000, 'unit_piasters': 800, 'count': 200},
    {'above': 5000, 'unit_piasters': 600, 'count': 0},
  ],
  'whatsapp_count': 100,
  'whatsapp_piasters': 7500,
  'ai_count': 0,
  'ai_piasters': 0,
  'discount_bp': 1000,
  'discount_piasters': 116000,
  'total_piasters': 1051500,
  'paid_piasters': undone ? 0 : paid,
  'subjects': [
    {'name': 'كيميا', 'grade': 'ثالثة ثانوي', 'count': 700},
    {'name': 'فيزيا', 'grade': null, 'count': 500},
  ],
  'payments': [
    if (paid > 0)
      {
        'id': 'pay1',
        'receipt': 31,
        'kind': 'payment',
        'amount_piasters': paid,
        'method': 'bank',
        'note': 'تحويل',
        'at': '2026-12-10T09:00:00Z',
        'undone': undone,
      },
    if (undone)
      {
        'id': 'pay2',
        'receipt': 32,
        'kind': 'reversal',
        'amount_piasters': -paid,
        'method': 'bank',
        'note': 'تحويل غلط',
        'at': '2026-12-11T09:00:00Z',
        'undone': false,
      },
  ],
};

Json invoiceRowJson(
  String id,
  String month,
  String state, {
  int paid = 0,
  String? center,
}) => {
  'id': id,
  'center_name': center,
  'month': month,
  'seq': 7,
  'subscriptions': 1200,
  'total_piasters': 1051500,
  'paid_piasters': paid,
  'due_on': '2026-12-15',
  'state': state,
};

/// The owner's bill in memory. Records every call in [calls].
class FakeBilling implements BillingRepository {
  final calls = <String>[];
  Failure? failNext;
  bool hasPlan = true;
  Json dueJson = {
    'due_piasters': 0,
    'due_on': null,
    'overdue': false,
    'lock_on': null,
  };

  static Json owed({required bool overdue}) => {
    'due_piasters': 551500,
    'due_on': '2026-12-15',
    'overdue': overdue,
    'lock_on': '2026-12-29',
  };

  Future<Result<T>> _answer<T>(String call, T value) async {
    final failure = failNext;
    failNext = null;
    if (failure != null) return Err(failure);
    calls.add(call);
    return Ok(value);
  }

  @override
  Future<Result<BillingDue>> due() =>
      _answer('due', BillingDue.fromJson(dueJson));

  @override
  Future<Result<BillingMonth>> month() => _answer(
    'month',
    BillingMonth.fromJson({
      'month': '2026-12-01',
      'subscriptions': 1200,
      'issue_day': 5,
      'due': dueJson,
      'bill': hasPlan ? invoiceJson() : null,
    }),
  );

  @override
  Future<Result<List<InvoiceRow>>> invoices({InvoiceRow? after}) => _answer(
    'invoices ${after?.month}',
    [
      invoiceRowJson('i1', '2026-11-01', 'overdue', paid: 500000),
      invoiceRowJson('i0', '2026-10-01', 'paid', paid: 1051500),
    ].map(InvoiceRow.fromJson).toList(),
  );

  @override
  Future<Result<Invoice>> invoice(String id) =>
      _answer('invoice $id', Invoice.fromJson(invoiceJson()));
}
