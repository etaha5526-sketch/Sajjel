import 'package:centers_app/core/money/money.dart';
import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/features/cashbox/domain/cash_models.dart';
import 'package:centers_app/features/payments/domain/payment_models.dart';

/// The cashbox of the signed-in owner's or staff member's center.
abstract interface class CashRepository {
  static const pageSize = 50;
  static const daysPageSize = 30;

  Future<Result<CashToday>> today();

  /// The same [requestId] again records nothing new.
  Future<Result<void>> save({
    required String requestId,
    required CashType type,
    required Money amount,
    required PaymentMethod method,
    String? category,
    String? note,
    String? day,
  });

  Future<Result<void>> undo(int id, String reason);

  Future<Result<List<CashEntry>>> entries({
    required String from,
    required String to,
    CashKind? kind,
    CashEntry? after,
  });

  /// What a close of [day] would say.
  Future<Result<CashDrawer>> preview(String day);

  /// Refused when the expected cash is no longer [expected].
  Future<Result<void>> close(
    String day, {
    required Money expected,
    required Money counted,
    String? note,
  });

  Future<Result<void>> reopen(String day, String reason);

  Future<Result<List<ClosedDay>>> days({ClosedDay? after});

  Future<Result<CashReport>> report(String from, String to);
}
