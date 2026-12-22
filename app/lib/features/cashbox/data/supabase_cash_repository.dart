import 'package:centers_app/core/json.dart';
import 'package:centers_app/core/money/money.dart';
import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/core/supabase/supabase_gateway.dart';
import 'package:centers_app/features/cashbox/domain/cash_models.dart';
import 'package:centers_app/features/cashbox/domain/cash_repository.dart';
import 'package:centers_app/features/payments/domain/payment_models.dart';

class SupabaseCashRepository implements CashRepository {
  const new(this._gateway);

  final SupabaseGateway _gateway;

  @override
  Future<Result<CashToday>> today() => _gateway.rpc(
    'cash_today',
    parse: (data) => CashToday.fromJson(data! as Json),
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
  }) => _gateway.rpc(
    'save_cash_entry',
    params: {
      'p_request_id': requestId,
      'p_type': type.wire,
      'p_amount_piasters': amount.piasters,
      'p_method': method.name,
      'p_category': category,
      'p_note': note,
      'p_date': day,
    },
    parse: (_) {},
  );

  @override
  Future<Result<void>> undo(int id, String reason) => _gateway.rpc(
    'undo_cash_entry',
    params: {'p_entry_id': id, 'p_reason': reason},
    parse: (_) {},
  );

  @override
  Future<Result<List<CashEntry>>> entries({
    required String from,
    required String to,
    CashKind? kind,
    CashEntry? after,
  }) => _gateway.rpc(
    'cash_entries',
    params: {
      'p_from': from,
      'p_to': to,
      'p_kind': kind?.wire,
      'p_before_date': after?.day,
      'p_before_id': after?.id,
      'p_limit': CashRepository.pageSize,
    },
    parse: (data) => jsonList(data, CashEntry.fromJson),
  );

  @override
  Future<Result<CashDrawer>> preview(String day) => _gateway.rpc(
    'cash_close_preview',
    params: {'p_date': day},
    parse: (data) => CashDrawer.fromJson(data! as Json),
  );

  @override
  Future<Result<void>> close(
    String day, {
    required Money expected,
    required Money counted,
    String? note,
  }) => _gateway.rpc(
    'close_cash_day',
    params: {
      'p_date': day,
      'p_expected_piasters': expected.piasters,
      'p_counted_piasters': counted.piasters,
      'p_note': note,
    },
    parse: (_) {},
  );

  @override
  Future<Result<void>> reopen(String day, String reason) => _gateway.rpc(
    'reopen_cash_day',
    params: {'p_date': day, 'p_reason': reason},
    parse: (_) {},
  );

  @override
  Future<Result<List<ClosedDay>>> days({ClosedDay? after}) => _gateway.rpc(
    'cash_days',
    params: {'p_before': after?.day, 'p_limit': CashRepository.daysPageSize},
    parse: (data) => jsonList(data, ClosedDay.fromJson),
  );

  @override
  Future<Result<CashReport>> report(String from, String to) => _gateway.rpc(
    'cash_report',
    params: {'p_from': from, 'p_to': to},
    parse: (data) => CashReport.fromJson(data! as Json),
  );
}
