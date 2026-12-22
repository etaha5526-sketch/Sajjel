import 'package:centers_app/core/error/failure.dart';
import 'package:centers_app/core/json.dart';
import 'package:centers_app/core/money/money.dart';
import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/features/accounting/domain/accounting_models.dart';
import 'package:centers_app/features/accounting/domain/accounting_repository.dart';
import 'package:centers_app/features/payments/domain/payment_models.dart';

/// Teacher accounts in memory. Records every call in [calls]. Like the server,
/// it leaves the center's money out when the teacher `u-1` asks for himself.
class FakeAccounting implements AccountingRepository {
  final calls = <String>[];
  final requests = <String>[];
  Failure? failNext;
  int balance = 150000;
  bool closed = false;
  String? toClose = '2026-11-01';
  List<Json> teachers = [
    line('t1', 'أ. سامي', 150000),
    {...line('t2', 'أ. هالة', -5000), 'left': true, 'pending': 700},
  ];
  List<Json> payoutRows = [
    for (var i = 31; i > 0; i--)
      {
        'id': i,
        'paid_on': '2026-12-20',
        'amount_piasters': 1000 * i,
        'method': 'cash',
        'note': i == 31 ? 'دفعة أولى' : null,
        'paid_by': 'منى',
        'undone_reason': i == 30 ? 'مبلغ غلط' : null,
      },
  ];

  static Json line(String id, String name, int balance) => {
    'id': id,
    'name': name,
    'left': false,
    'dues': 200000,
    'paid': 50000,
    'balance': balance,
    'pending': 0,
  };

  static Json figures(int scale) => {
    'package_students': 3 * scale,
    'subscription_students': 5 * scale,
    'per_session_students': 2 * scale,
    'present': 40 * scale,
    'collected': 200000 * scale,
    'teacher': 120000 * scale,
    'center': 80000 * scale,
    'pending': 0,
    'unpaid': 30000 * scale,
  };

  Future<Result<T>> _answer<T>(String call, T Function() value) async {
    calls.add(call);
    final failure = failNext;
    failNext = null;
    return failure == null ? Ok(value()) : Err(failure);
  }

  @override
  Future<Result<CenterMonth>> centerMonth(String month) => _answer(
    'month $month',
    () => CenterMonth.fromJson({
      'closed': closed,
      'to_close': toClose,
      'collected': 900000,
      'teachers_share': 400000,
      'center_share': 499300,
      'pending': 700,
      'paid_out': 100000,
      'owed': 150000,
      'teachers': teachers,
    }),
  );

  @override
  Future<Result<MyDues>> myDues(String month) => _answer(
    'mine $month',
    () => MyDues.fromJson({
      'dues': 400000,
      'paid': 100000,
      'balance': 145000,
      'centers': [
        for (final t in teachers)
          {...t, 'waiting': t['pending'] != 0}..remove('pending'),
      ],
    }),
  );

  @override
  Future<Result<CalcReport>> report(
    String centerId,
    String teacherId, {
    required String from,
    required String to,
  }) => _answer('report $centerId $teacherId $from $to', () {
    Json seen(Json f) => teacherId != 'u-1'
        ? f
        : ({...f}..removeWhere(
            (k, _) => {'collected', 'center', 'pending', 'unpaid'}.contains(k),
          ));
    return CalcReport.fromJson({
      'center': 'سنتر النور',
      'teacher_name': 'أ. سامي',
      'from': from,
      'to': to,
      'closed': closed,
      'total': seen(figures(3)),
      'subjects': [
        {...seen(figures(1)), 'title': 'فيزياء · تالتة ثانوي'},
        {...seen(figures(2)), 'title': 'كيمياء · تالتة ثانوي'},
      ],
      'paid_out': 50000,
      'balance': balance,
      'waiting': false,
    });
  });

  @override
  Future<Result<void>> pay(
    String teacherId,
    Money amount,
    PaymentMethod method, {
    required String requestId,
    String? note,
  }) {
    requests.add(requestId);
    return _answer(
      'pay $teacherId ${amount.piasters} ${method.name} $note',
      () => balance -= amount.piasters,
    );
  }

  @override
  Future<Result<void>> undoPayout(int id, String reason) => _answer(
    'undo $id $reason',
    () => payoutRows = [
      for (final p in payoutRows)
        if (p['id'] == id) {...p, 'undone_reason': reason} else p,
    ],
  );

  @override
  Future<Result<List<Payout>>> payouts(
    String centerId,
    String teacherId, {
    Payout? after,
  }) => _answer('payouts $centerId $teacherId ${after?.id}', () {
    return [
      for (final p in payoutRows)
        if (after == null || (p['id']! as int) < after.id)
          Payout.fromJson(teacherId == 'u-1' ? {...p, 'paid_by': null} : p),
    ].take(AccountingRepository.pageSize).toList();
  });

  @override
  Future<Result<void>> closeMonth(String month) =>
      _answer('close $month', () => toClose = null);
}
