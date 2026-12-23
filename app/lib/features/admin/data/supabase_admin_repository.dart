import 'package:centers_app/core/money/money.dart';
import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/core/supabase/supabase_gateway.dart';
import 'package:centers_app/features/admin/domain/admin_models.dart';
import 'package:centers_app/features/admin/domain/admin_repository.dart';
import 'package:centers_app/features/billing/domain/billing_models.dart';
import 'package:centers_app/features/payments/domain/payment_models.dart';

/// [AdminRepository] over the `admin_*` database functions.
class SupabaseAdminRepository implements AdminRepository {
  const new(this._gateway);

  final SupabaseGateway _gateway;

  static List<T> Function(Object?) _rows<T>(T Function(Json) parse) =>
      (data) => [for (final row in data! as List) parse(row as Json)];

  static void _nothing(Object? _) {}

  @override
  Future<Result<DashboardStats>> dashboard() => _gateway.rpc(
    'admin_dashboard',
    parse: (d) => DashboardStats.fromJson(d! as Json),
  );

  @override
  Future<Result<List<JobProblem>>> problems() => _gateway.rpc(
    'admin_problems',
    parse: (d) => jsonList(d, JobProblem.fromJson),
  );

  @override
  Future<Result<List<DeletionRequest>>> deletions() => _gateway.rpc(
    'admin_deletion_requests',
    parse: (d) => jsonList(d, DeletionRequest.fromJson),
  );

  @override
  Future<Result<void>> finishDeletion(String userId) => _gateway.rpc(
    'admin_finish_deletion',
    params: {'p_user_id': userId},
    parse: _nothing,
  );

  @override
  Future<Result<List<CenterRow>>> centers({
    String search = '',
    CenterRow? after,
  }) => _gateway.rpc(
    'admin_centers',
    params: {
      'p_search': search,
      'p_after_name': after?.name,
      'p_after_id': after?.id,
      'p_limit': AdminRepository.pageSize,
    },
    parse: _rows(CenterRow.fromJson),
  );

  @override
  Future<Result<CenterDetails>> center(String id) => _gateway.rpc(
    'admin_center',
    params: {'p_center_id': id},
    parse: (d) => CenterDetails.fromJson(d! as Json),
  );

  @override
  Future<Result<CreatedCenter>> createCenter({
    required String name,
    required String ownerName,
    required String ownerUsername,
    String? code,
  }) async {
    final res = await _gateway.invoke('admin-create-center', {
      'name': name.trim(),
      'owner_display_name': ownerName.trim(),
      'owner_username': ownerUsername.trim(),
      'center_code': ?code,
    });
    return switch (res) {
      Err(:final failure) => Err(failure),
      Ok(:final value) => Ok(
        CreatedCenter(
          id: value['center_id']! as String,
          credentials: NewCredentials(
            login: value['owner_username']! as String,
            password: value['owner_password']! as String,
            centerCode: value['center_code']! as String,
          ),
        ),
      ),
    };
  }

  @override
  Future<Result<void>> renameCenter(String id, String name) => _gateway.rpc(
    'admin_rename_center',
    params: {'p_center_id': id, 'p_name': name},
    parse: _nothing,
  );

  @override
  Future<Result<void>> setCenterSuspended(
    String id, {
    required bool suspended,
  }) => _gateway.rpc(
    'admin_set_center_status',
    params: {'p_center_id': id, 'p_status': suspended ? 'suspended' : 'active'},
    parse: _nothing,
  );

  @override
  Future<Result<void>> setCenterPlan(
    String centerId, {
    required String planId,
    required int discountBp,
  }) => _gateway.rpc(
    'admin_set_center_plan',
    params: {
      'p_center_id': centerId,
      'p_plan_id': planId,
      'p_discount_bp': discountBp,
    },
    parse: _nothing,
  );

  @override
  Future<Result<List<StudentRow>>> students(
    String centerId, {
    String search = '',
    StudentRow? after,
  }) => _gateway.rpc(
    'admin_students',
    params: {
      'p_center_id': centerId,
      'p_search': search,
      'p_after_number': after?.number,
      'p_limit': AdminRepository.pageSize,
    },
    parse: _rows(StudentRow.fromJson),
  );

  @override
  Future<Result<StudentDetails>> student(String id) => _gateway.rpc(
    'admin_student',
    params: {'p_student_id': id},
    parse: (d) => StudentDetails.fromJson(d! as Json),
  );

  @override
  Future<Result<List<TeacherRow>>> teachers({
    String search = '',
    TeacherRow? after,
  }) => _gateway.rpc(
    'admin_teachers',
    params: {
      'p_search': search,
      'p_after_name': after?.name,
      'p_after_id': after?.userId,
      'p_limit': AdminRepository.pageSize,
    },
    parse: _rows(TeacherRow.fromJson),
  );

  @override
  Future<Result<String>> resetPassword(String userId) =>
      _gateway.resetPassword(userId);

  @override
  Future<Result<void>> setAccountDisabled(
    String userId, {
    required bool disabled,
  }) => _gateway.rpc(
    'admin_set_account_disabled',
    params: {'p_user_id': userId, 'p_disabled': disabled},
    parse: _nothing,
  );

  @override
  Future<Result<List<PlatformPlan>>> plans() =>
      _gateway.rpc('admin_plans', parse: _rows(PlatformPlan.fromJson));

  @override
  Future<Result<void>> savePlan({
    required String name,
    required List<PlanTier> tiers,
    required Money whatsapp,
    required Money aiCall,
    String? id,
  }) => _gateway.rpc(
    'admin_save_plan',
    params: {
      'p_plan_id': id,
      'p_name': name,
      'p_tiers': [
        for (final t in tiers)
          {'above': t.above, 'unit_piasters': t.unit.piasters},
      ],
      'p_whatsapp_piasters': whatsapp.piasters,
      'p_ai_call_piasters': aiCall.piasters,
    },
    parse: _nothing,
  );

  @override
  Future<Result<void>> archivePlan(String id) => _gateway.rpc(
    'admin_archive_plan',
    params: {'p_plan_id': id},
    parse: _nothing,
  );

  @override
  Future<Result<PlatformRevenue>> billing() => _gateway.rpc(
    'admin_billing',
    parse: (data) => PlatformRevenue.fromJson(data! as Json),
  );

  @override
  Future<Result<List<UsageRow>>> usage(String month, {UsageRow? after}) =>
      _gateway.rpc(
        'admin_usage',
        params: {
          'p_month': month,
          'p_after_name': after?.name,
          'p_after_id': after?.id,
          'p_limit': AdminRepository.pageSize,
        },
        parse: _rows(UsageRow.fromJson),
      );

  @override
  Future<Result<List<InvoiceRow>>> invoices({
    InvoiceState? state,
    String? centerId,
    InvoiceRow? after,
  }) => _gateway.rpc(
    'admin_invoices',
    params: {
      'p_state': state?.name,
      'p_center_id': centerId,
      'p_before': after?.number,
      'p_limit': AdminRepository.pageSize,
    },
    parse: _rows(InvoiceRow.fromJson),
  );

  @override
  Future<Result<Invoice>> invoice(String id) => _gateway.rpc(
    'admin_invoice',
    params: {'p_id': id},
    parse: (data) => Invoice.fromJson(data! as Json),
  );

  @override
  Future<Result<void>> payInvoice(
    String id,
    Money amount,
    PaymentMethod method, {
    required String requestId,
    String note = '',
  }) => _gateway.rpc(
    'admin_pay_invoice',
    params: {
      'p_invoice_id': id,
      'p_amount_piasters': amount.piasters,
      'p_method': method.name,
      'p_request_id': requestId,
      'p_note': note,
    },
    parse: _nothing,
  );

  @override
  Future<Result<void>> undoInvoicePayment(String paymentId, String reason) =>
      _gateway.rpc(
        'admin_undo_invoice_payment',
        params: {'p_payment_id': paymentId, 'p_reason': reason},
        parse: _nothing,
      );

  @override
  Future<Result<void>> setBillingTerms(BillingTerms terms) => _gateway.rpc(
    'admin_set_billing_terms',
    params: {
      'p_issue_day': terms.issueDay,
      'p_due_days': terms.dueDays,
      'p_grace_days': terms.graceDays,
    },
    parse: _nothing,
  );

  @override
  Future<Result<void>> extendInvoice(String id, String dueOn, String reason) =>
      _gateway.rpc(
        'admin_extend_invoice',
        params: {'p_invoice_id': id, 'p_due_on': dueOn, 'p_reason': reason},
        parse: _nothing,
      );

  @override
  Future<Result<WhatsappOverview>> whatsapp() => _gateway.rpc(
    'admin_whatsapp',
    parse: (data) => WhatsappOverview.fromJson(data! as Json),
  );

  @override
  Future<Result<void>> setWhatsapp({required bool enabled, String? centerId}) =>
      _gateway.rpc(
        'admin_set_feature',
        params: {
          'p_key': 'whatsapp',
          'p_enabled': enabled,
          'p_center_id': centerId,
        },
        parse: _nothing,
      );

  @override
  Future<Result<void>> setTemplateApproved(
    String id, {
    required bool approved,
  }) => _gateway.rpc(
    'admin_set_template',
    params: {'p_id': id, 'p_approved': approved},
    parse: _nothing,
  );

  @override
  Future<Result<List<AuditEntry>>> audit({
    bool securityOnly = false,
    String? centerId,
    AuditEntry? after,
  }) => _gateway.rpc(
    'admin_audit',
    params: {
      'p_center_id': centerId,
      'p_security': securityOnly,
      'p_before': after?.at.toUtc().toIso8601String(),
      'p_before_id': after?.id,
      'p_limit': AdminRepository.pageSize,
    },
    parse: _rows(AuditEntry.fromJson),
  );
}
