import 'package:centers_app/core/money/money.dart';
import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/features/payments/domain/payment_models.dart';
import 'package:centers_app/features/payments/domain/sale.dart';

/// Subscriptions, payments and receipts. Every change takes a request id made
/// once per action, so trying again after a lost answer never pays twice.
abstract interface class PaymentRepository {
  static const pageSize = 50;

  /// Null: the signed-in student himself.
  Future<Result<StudentAccount>> account(String? studentId);

  /// Returns the receipt, or null when nothing was paid now.
  Future<Result<String?>> sell(
    String studentId,
    SaleItem item, {
    required String startsOn,
    required String requestId,
    Money discount = Money.zero,
    String? discountReason,
    Money paid = Money.zero,
    PaymentMethod method = PaymentMethod.cash,
  });

  /// Returns the receipts: one per subscription, oldest debt first. With
  /// [subscriptionId] pays that one only.
  Future<Result<List<String>>> collect(
    String studentId,
    Money amount,
    PaymentMethod method, {
    required String requestId,
    String? subscriptionId,
  });

  /// Returns the receipt of the void.
  Future<Result<String>> voidPayment(
    String id,
    String reason, {
    required String requestId,
  });

  /// Returns the receipt of the refund. The subscription stops.
  Future<Result<String>> refund(
    String id,
    Money amount,
    PaymentMethod method,
    String reason, {
    required String requestId,
  });

  /// Only while nothing is paid on it.
  Future<Result<void>> cancelSubscription(String id, String reason);

  Future<Result<List<Receipt>>> receipts(List<String> ids);

  /// Newest first; a student gets his own.
  Future<Result<List<ReceiptRow>>> receiptList({
    String? studentId,
    String? number,
    String? date,
    ReceiptRow? after,
  });

  Future<Result<List<DueRow>>> dues({String? subjectId, DueRow? after});
  Future<Result<List<RenewalRow>>> renewals({
    String? subjectId,
    RenewalRow? after,
  });
}

/// A receipt ready to print: every text already in the user's language.
typedef ReceiptPaper = ({
  String center,
  String title,
  List<(String, String)> head,
  List<ReceiptBlock> blocks,
  (String, String)? total,
});

/// One receipt number and what it is for.
typedef ReceiptBlock = ({String title, List<(String, String)> lines});

/// The phone's print screen, or its share sheet.
abstract interface class ReceiptOutput {
  Future<void> send(ReceiptPaper paper, {required bool share});
}
