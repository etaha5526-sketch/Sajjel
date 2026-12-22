import 'package:centers_app/core/json.dart';
import 'package:centers_app/core/money/money.dart';
import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/core/supabase/supabase_gateway.dart';
import 'package:centers_app/features/accounting/domain/accounting_models.dart';
import 'package:centers_app/features/accounting/domain/accounting_repository.dart';
import 'package:centers_app/features/payments/domain/payment_models.dart';

/// Every figure is computed by the database.
class SupabaseAccountingRepository implements AccountingRepository {
  const new(this._gateway);

  final SupabaseGateway _gateway;

  @override
  Future<Result<CenterMonth>> centerMonth(String month) => _gateway.rpc(
    'accounting_month',
    params: {'p_month': month},
    parse: (data) => CenterMonth.fromJson(data! as Json),
  );

  @override
  Future<Result<MyDues>> myDues(String month) => _gateway.rpc(
    'my_dues',
    params: {'p_month': month},
    parse: (data) => MyDues.fromJson(data! as Json),
  );

  @override
  Future<Result<CalcReport>> report(
    String centerId,
    String teacherId, {
    required String from,
    required String to,
  }) => _gateway.rpc(
    'calc_report',
    params: {
      'p_center_id': centerId,
      'p_teacher_user_id': teacherId,
      'p_from': from,
      'p_to': to,
    },
    parse: (data) => CalcReport.fromJson(data! as Json),
  );

  @override
  Future<Result<void>> pay(
    String teacherId,
    Money amount,
    PaymentMethod method, {
    required String requestId,
    String? note,
  }) => _gateway.rpc(
    'pay_teacher',
    params: {
      'p_teacher_user_id': teacherId,
      'p_amount_piasters': amount.piasters,
      'p_method': method.name,
      'p_request_id': requestId,
      'p_note': note,
    },
    parse: (_) {},
  );

  @override
  Future<Result<void>> undoPayout(int id, String reason) => _gateway.rpc(
    'undo_teacher_payout',
    params: {'p_payout_id': id, 'p_reason': reason},
    parse: (_) {},
  );

  @override
  Future<Result<List<Payout>>> payouts(
    String centerId,
    String teacherId, {
    Payout? after,
  }) => _gateway.rpc(
    'teacher_payouts',
    params: {
      'p_center_id': centerId,
      'p_teacher_user_id': teacherId,
      'p_before_id': after?.id,
      'p_limit': AccountingRepository.pageSize,
    },
    parse: (data) => jsonList(data, Payout.fromJson),
  );

  @override
  Future<Result<void>> closeMonth(String month) =>
      _gateway.rpc('close_month', params: {'p_month': month}, parse: (_) {});
}
