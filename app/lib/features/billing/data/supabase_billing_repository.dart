import 'package:centers_app/core/json.dart';
import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/core/supabase/supabase_gateway.dart';
import 'package:centers_app/features/billing/domain/billing_models.dart';
import 'package:centers_app/features/billing/domain/billing_repository.dart';

class SupabaseBillingRepository implements BillingRepository {
  const new(this._gateway);

  final SupabaseGateway _gateway;

  @override
  Future<Result<BillingDue>> due() => _gateway.rpc(
    'my_billing_due',
    parse: (data) => BillingDue.fromJson(data! as Json),
  );

  @override
  Future<Result<BillingMonth>> month() => _gateway.rpc(
    'my_billing',
    parse: (data) => BillingMonth.fromJson(data! as Json),
  );

  @override
  Future<Result<List<InvoiceRow>>> invoices({InvoiceRow? after}) =>
      _gateway.rpc(
        'my_invoices',
        params: {
          'p_before': after?.month,
          'p_limit': BillingRepository.pageSize,
        },
        parse: (data) => jsonList(data, InvoiceRow.fromJson),
      );

  @override
  Future<Result<Invoice>> invoice(String id) => _gateway.rpc(
    'my_invoice',
    params: {'p_id': id},
    parse: (data) => Invoice.fromJson(data! as Json),
  );
}
