import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/features/billing/domain/billing_models.dart';

/// What a center pays the platform, for its owner. Read only.
abstract interface class BillingRepository {
  Future<Result<BillingDue>> due();
  Future<Result<BillingMonth>> month();

  /// Newest first, in pages of [pageSize].
  Future<Result<List<InvoiceRow>>> invoices({InvoiceRow? after});
  Future<Result<Invoice>> invoice(String id);

  static const pageSize = 30;
}
