import 'package:centers_app/core/money/money.dart';
import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/features/admin/domain/admin_models.dart';
import 'package:centers_app/features/billing/domain/billing_models.dart';
import 'package:centers_app/features/payments/domain/payment_models.dart';

/// Everything the platform admin can do. The server checks the admin role and
/// TOTP on every call; the app only shows the screens.
abstract interface class AdminRepository {
  Future<Result<DashboardStats>> dashboard();

  /// What the nightly jobs found in the last 30 days, newest first.
  Future<Result<List<JobProblem>>> problems();
  Future<Result<List<DeletionRequest>>> deletions();

  /// Ends the login for good. A conflict when it owns a center still open.
  Future<Result<void>> finishDeletion(String userId);

  /// Pages of [pageSize]; [after] is the last row already shown.
  Future<Result<List<CenterRow>>> centers({String search, CenterRow? after});
  Future<Result<CenterDetails>> center(String id);
  Future<Result<CreatedCenter>> createCenter({
    required String name,
    required String ownerName,
    required String ownerUsername,
    String? code,
  });
  Future<Result<void>> renameCenter(String id, String name);
  Future<Result<void>> setCenterSuspended(String id, {required bool suspended});
  Future<Result<void>> setCenterPlan(
    String centerId, {
    required String planId,
    required int discountBp,
  });

  Future<Result<List<StudentRow>>> students(
    String centerId, {
    String search,
    StudentRow? after,
  });
  Future<Result<StudentDetails>> student(String id);

  Future<Result<List<TeacherRow>>> teachers({String search, TeacherRow? after});

  /// Returns the temporary password, shown once.
  Future<Result<String>> resetPassword(String userId);
  Future<Result<void>> setAccountDisabled(
    String userId, {
    required bool disabled,
  });

  Future<Result<List<PlatformPlan>>> plans();
  Future<Result<void>> savePlan({
    required String name,
    required List<PlanTier> tiers,
    required Money whatsapp,
    required Money aiCall,
    String? id,
  });
  Future<Result<void>> archivePlan(String id);

  Future<Result<PlatformRevenue>> billing();

  /// [month] is its first day. Later pages start after [after].
  Future<Result<List<UsageRow>>> usage(String month, {UsageRow? after});

  /// Newest first; of all centers when [centerId] is null.
  Future<Result<List<InvoiceRow>>> invoices({
    InvoiceState? state,
    String? centerId,
    InvoiceRow? after,
  });
  Future<Result<Invoice>> invoice(String id);

  /// The same [requestId] pays only once.
  Future<Result<void>> payInvoice(
    String id,
    Money amount,
    PaymentMethod method, {
    required String requestId,
    String note,
  });
  Future<Result<void>> undoInvoicePayment(String paymentId, String reason);
  Future<Result<void>> setBillingTerms(BillingTerms terms);

  /// Moves the last day to pay, `yyyy-MM-dd`.
  Future<Result<void>> extendInvoice(String id, String dueOn, String reason);

  Future<Result<WhatsappOverview>> whatsapp();

  /// For one center, or for the whole platform when [centerId] is null.
  Future<Result<void>> setWhatsapp({required bool enabled, String? centerId});
  Future<Result<void>> setTemplateApproved(String id, {required bool approved});

  Future<Result<List<AuditEntry>>> audit({
    bool securityOnly,
    String? centerId,
    AuditEntry? after,
  });

  static const pageSize = 30;
}
