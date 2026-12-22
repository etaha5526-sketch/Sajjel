import 'package:centers_app/core/error/failure.dart';
import 'package:centers_app/core/json.dart';
import 'package:centers_app/core/money/money.dart';
import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/features/cashbox/domain/cash_models.dart';
import 'package:centers_app/features/cashbox/domain/cash_repository.dart';
import 'package:centers_app/features/payments/domain/payment_models.dart';
import 'package:centers_app/features/teachers/presentation/teacher_providers.dart';

/// A cashbox in memory. Records every call in [calls].
class FakeCash implements CashRepository {
  final calls = <String>[];
  final requests = <String>[];
  Failure? failNext;
  bool todayClosed = false;
  String? waitingFrom;
  String openFrom = centerToday();
  int expected = 130000;

  Json get _drawer => {
    'opening': 50000,
    'cash_in': 100000,
    'cash_out': 20000,
    'put_in': 0,
    'taken_out': 0,
    'electronic': 7000,
    'expected': expected,
  };

  List<Json> rows = [
    {
      'id': 9,
      'day': '2026-12-22',
      'kind': 'expense',
      'method': 'cash',
      'amount_piasters': -12000,
      'category': 'أدوات',
      'note': 'ورق',
      'staff': 'منى',
      'mine': true,
    },
    {
      'id': 8,
      'day': '2026-12-22',
      'kind': 'income',
      'method': 'wallet',
      'amount_piasters': 7000,
      'category': 'كتب',
      'staff': 'صاحب السنتر',
      'mine': false,
    },
    {
      'id': 7,
      'day': '2026-12-22',
      'kind': 'payment',
      'method': 'cash',
      'amount_piasters': 30000,
      'receipt_number': '2026-14',
      'student': 'طالب 1001',
      'staff': 'منى',
      'mine': true,
    },
    {
      'id': 6,
      'day': '2026-12-21',
      'kind': 'transfer',
      'method': 'cash',
      'amount_piasters': -5000,
      'staff': 'منى',
      'mine': true,
      'undone_reason': 'مبلغ غلط',
    },
  ];

  Future<Result<T>> _answer<T>(String call, T Function() value) async {
    calls.add(call);
    final failure = failNext;
    failNext = null;
    return failure == null ? Ok(value()) : Err(failure);
  }

  @override
  Future<Result<CashToday>> today() => _answer(
    'today',
    () => CashToday.fromJson({
      ..._drawer,
      'today': centerToday(),
      'closed_on': todayClosed ? centerToday() : null,
      'open_from': openFrom,
      'waiting_from': waitingFrom,
      'categories': {
        'expense': ['أدوات'],
      },
    }),
  );

  @override
  Future<Result<void>> save({
    required String requestId,
    required CashType type,
    required Money amount,
    required PaymentMethod method,
    String? category,
    String? note,
    String? day,
  }) {
    requests.add(requestId);
    return _answer(
      'save ${type.wire} ${amount.piasters} ${method.name} $category $note '
      '$day',
      () {},
    );
  }

  @override
  Future<Result<void>> undo(int id, String reason) =>
      _answer('undo $id $reason', () {});

  @override
  Future<Result<List<CashEntry>>> entries({
    required String from,
    required String to,
    CashKind? kind,
    CashEntry? after,
  }) => _answer(
    'entries $from $to ${kind?.wire} ${after?.id}',
    () => [
      for (final r in rows)
        if (kind == null || r['kind'] == kind.wire) CashEntry.fromJson(r),
    ],
  );

  @override
  Future<Result<CashDrawer>> preview(String day) =>
      _answer('preview $day', () => CashDrawer.fromJson(_drawer));

  @override
  Future<Result<void>> close(
    String day, {
    required Money expected,
    required Money counted,
    String? note,
  }) => _answer(
    'close $day ${expected.piasters} ${counted.piasters} $note',
    () {},
  );

  @override
  Future<Result<void>> reopen(String day, String reason) =>
      _answer('reopen $day $reason', () {});

  @override
  Future<Result<List<ClosedDay>>> days({ClosedDay? after}) => _answer(
    'days ${after?.day}',
    () => [
      ClosedDay.fromJson(const {
        'day': '2026-12-21',
        'from_day': '2026-12-19',
        'opening': 0,
        'expected': 50500,
        'counted': 50000,
        'electronic': 0,
        'note': 'ناقص خمسة',
        'closed_by': 'منى',
        'last': true,
        'reopened': [
          {
            'reason': 'عدّيت غلط',
            'by': 'صاحب السنتر',
            'counted': 40000,
            'expected': 50500,
          },
        ],
      }),
      ClosedDay.fromJson(const {
        'day': '2026-12-18',
        'from_day': '2026-12-18',
        'opening': 0,
        'expected': 0,
        'counted': 0,
        'electronic': 0,
        'closed_by': 'منى',
        'last': false,
        'reopened': <Json>[],
      }),
    ],
  );

  @override
  Future<Result<CashReport>> report(String from, String to) => _answer(
    'report $from $to',
    () => CashReport.fromJson(const {
      'collected': 900000,
      'returned': 20000,
      'other_income': 7000,
      'expenses': 150000,
      'payouts': 300000,
      'net': 437000,
      'put_in': 0,
      'taken_out': 100000,
      'difference': -500,
      'by_month': false,
      'days': [
        {'day': '2026-12-21', 'income': 887000, 'expenses': 450000},
      ],
      'methods': [
        {'method': 'cash', 'in': 800000, 'out': 470000},
        {'method': 'wallet', 'in': 107000, 'out': 0},
      ],
      'categories': [
        {'kind': 'income', 'name': 'كتب', 'amount': 7000},
        {'kind': 'expense', 'name': 'إيجار', 'amount': 150000},
      ],
      'staff': [
        {'name': 'منى', 'in': 907000, 'out': 470000},
      ],
    }),
  );
}
