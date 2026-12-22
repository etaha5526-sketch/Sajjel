import 'package:centers_app/core/money/money.dart';
import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/features/accounting/domain/accounting_models.dart';
import 'package:centers_app/features/payments/domain/payment_models.dart';

/// Dates are `yyyy-MM-dd`, center time; a month is its first day.
abstract interface class AccountingRepository {
  static const pageSize = 30;

  Future<Result<CenterMonth>> centerMonth(String month);
  Future<Result<MyDues>> myDues(String month);
  Future<Result<CalcReport>> report(
    String centerId,
    String teacherId, {
    required String from,
    required String to,
  });

  /// Refused as a conflict when it is more than what he is owed. The same
  /// [requestId] never pays twice.
  Future<Result<void>> pay(
    String teacherId,
    Money amount,
    PaymentMethod method, {
    required String requestId,
    String? note,
  });
  Future<Result<void>> undoPayout(int id, String reason);
  Future<Result<List<Payout>>> payouts(
    String centerId,
    String teacherId, {
    Payout? after,
  });

  /// Also closes the older months that are still open.
  Future<Result<void>> closeMonth(String month);
}
