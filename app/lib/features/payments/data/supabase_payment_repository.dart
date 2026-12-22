import 'package:centers_app/core/json.dart';
import 'package:centers_app/core/money/money.dart';
import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/core/supabase/supabase_gateway.dart';
import 'package:centers_app/features/payments/domain/payment_models.dart';
import 'package:centers_app/features/payments/domain/payment_repository.dart';
import 'package:centers_app/features/payments/domain/sale.dart';

/// Every call is a database function: it checks the permission and does the
/// arithmetic.
class SupabasePaymentRepository implements PaymentRepository {
  const new(this._gateway);

  final SupabaseGateway _gateway;

  static String _receipt(Object? data) =>
      ((data! as List).single as Json)['payment_id']! as String;

  @override
  Future<Result<StudentAccount>> account(String? studentId) => _gateway.rpc(
    'student_account',
    params: {'p_student_id': studentId},
    parse: (data) => StudentAccount.fromJson(data! as Json),
  );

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
  }) => _gateway.rpc(
    'sell_subscription',
    params: {
      'p_student_id': studentId,
      'p_request_id': requestId,
      'p_subject_price_id': item.priceId,
      'p_package_version_id': item.packageVersionId,
      'p_starts_on': startsOn,
      'p_discount_piasters': discount.piasters,
      'p_discount_reason': discountReason,
      'p_pay_piasters': paid.piasters,
      'p_method': method.name,
    },
    parse: (data) => ((data! as List).single as Json)['payment_id'] as String?,
  );

  @override
  Future<Result<List<String>>> collect(
    String studentId,
    Money amount,
    PaymentMethod method, {
    required String requestId,
    String? subscriptionId,
  }) => _gateway.rpc(
    subscriptionId == null ? 'collect_dues' : 'collect_payment',
    params: {
      if (subscriptionId == null)
        'p_student_id': studentId
      else
        'p_subscription_id': subscriptionId,
      'p_amount_piasters': amount.piasters,
      'p_method': method.name,
      'p_request_id': requestId,
    },
    parse: (data) => jsonList(data, (j) => j['payment_id']! as String),
  );

  @override
  Future<Result<String>> voidPayment(
    String id,
    String reason, {
    required String requestId,
  }) => _gateway.rpc(
    'void_payment',
    params: {'p_payment_id': id, 'p_reason': reason, 'p_request_id': requestId},
    parse: _receipt,
  );

  @override
  Future<Result<String>> refund(
    String id,
    Money amount,
    PaymentMethod method,
    String reason, {
    required String requestId,
  }) => _gateway.rpc(
    'refund_payment',
    params: {
      'p_payment_id': id,
      'p_reason': reason,
      'p_request_id': requestId,
      'p_amount_piasters': amount.piasters,
      'p_method': method.name,
    },
    parse: _receipt,
  );

  @override
  Future<Result<void>> cancelSubscription(String id, String reason) =>
      _gateway.rpc(
        'cancel_subscription',
        params: {'p_subscription_id': id, 'p_reason': reason},
        parse: (_) {},
      );

  @override
  Future<Result<List<Receipt>>> receipts(List<String> ids) => _gateway.rpc(
    'receipt_details',
    params: {'p_payment_ids': ids},
    parse: (data) => jsonList(data, Receipt.fromJson),
  );

  @override
  Future<Result<List<ReceiptRow>>> receiptList({
    String? studentId,
    String? number,
    String? date,
    ReceiptRow? after,
  }) => _gateway.rpc(
    'receipts',
    params: {
      'p_student_id': studentId,
      'p_number': number,
      'p_date': date,
      'p_before_year': after?.year,
      'p_before_seq': after?.seq,
      'p_limit': PaymentRepository.pageSize,
    },
    parse: (data) => jsonList(data, ReceiptRow.fromJson),
  );

  @override
  Future<Result<List<DueRow>>> dues({String? subjectId, DueRow? after}) =>
      _gateway.rpc(
        'students_owing',
        params: {
          'p_subject_id': subjectId,
          'p_after_due': after?.due.piasters,
          'p_after_id': after?.studentId,
          'p_limit': PaymentRepository.pageSize,
        },
        parse: (data) => jsonList(data, DueRow.fromJson),
      );

  @override
  Future<Result<List<RenewalRow>>> renewals({
    String? subjectId,
    RenewalRow? after,
  }) => _gateway.rpc(
    'renewals',
    params: {
      'p_subject_id': subjectId,
      'p_after_ends': after?.endsOn,
      'p_after_id': after?.id,
      'p_limit': PaymentRepository.pageSize,
    },
    parse: (data) => jsonList(data, RenewalRow.fromJson),
  );
}
