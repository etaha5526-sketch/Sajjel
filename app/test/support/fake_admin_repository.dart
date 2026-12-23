import 'package:centers_app/core/error/failure.dart';
import 'package:centers_app/core/money/money.dart';
import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/features/admin/domain/admin_models.dart';
import 'package:centers_app/features/admin/domain/admin_repository.dart';
import 'package:centers_app/features/billing/domain/billing_models.dart';
import 'package:centers_app/features/payments/domain/payment_models.dart';

import 'fake_billing.dart';

Json billingJson({int due = 0}) => {
  'since': '2026-09-01',
  'plan': 'أساسية',
  'month': '2026-12-01',
  'month_ends': '2026-12-31',
  'invoice_on': '2027-01-05',
  'due_piasters': due,
  'due_on': due == 0 ? null : '2026-12-15',
  'overdue': due > 0,
};

/// Answers from memory and records every change in [calls].
class FakeAdminRepository implements AdminRepository {
  final calls = <String>[];

  /// The next call that would work fails with this instead.
  Failure? failNext;
  bool suspended = false;
  int centerCount = 3;
  List<PlatformPlan> planList = [
    PlatformPlan.fromJson({
      'id': 'p1',
      'name': 'أساسية',
      'whatsapp_piasters': 50,
      'ai_call_piasters': 300,
      'centers': 0,
      'tiers': [
        {'above': 0, 'unit_piasters': 1000},
      ],
    }),
  ];

  Result<T> _answer<T>(T value) {
    final failure = failNext;
    failNext = null;
    return failure == null ? Ok(value) : Err(failure);
  }

  Future<Result<void>> _change(String call) async {
    final result = _answer<void>(null);
    if (result is Ok) calls.add(call);
    return result;
  }

  bool whatsappOn = false;
  bool approved = false;

  @override
  Future<Result<WhatsappOverview>> whatsapp() async => _answer(
    WhatsappOverview.fromJson({
      'enabled': whatsappOn,
      'connected': false,
      'waiting': 3,
      'templates': [
        {
          'id': 't1',
          'name': 'guardian_absence_alert',
          'body': 'السلام عليكم، {{1}} غاب',
          'approved': approved,
        },
      ],
      'centers': [
        {
          'id': 'c1',
          'name': 'سنتر النور',
          'sent': 120,
          'failed': 2,
          'cost': 9000,
        },
      ],
    }),
  );

  @override
  Future<Result<void>> setWhatsapp({
    required bool enabled,
    String? centerId,
  }) async {
    final result = await _change('whatsapp:$enabled:$centerId');
    if (result is Ok) whatsappOn = enabled;
    return result;
  }

  @override
  Future<Result<void>> setTemplateApproved(
    String id, {
    required bool approved,
  }) async {
    final result = await _change('template:$id:$approved');
    if (result is Ok) this.approved = approved;
    return result;
  }

  List<Json> problemRows = [];

  @override
  Future<Result<List<JobProblem>>> problems() async =>
      _answer([for (final p in problemRows) JobProblem.fromJson(p)]);

  List<Json> deletionRows = [];

  @override
  Future<Result<List<DeletionRequest>>> deletions() async =>
      _answer([for (final d in deletionRows) DeletionRequest.fromJson(d)]);

  @override
  Future<Result<void>> finishDeletion(String userId) async {
    final result = await _change('finishDeletion:$userId');
    if (result is Ok) deletionRows = [];
    return result;
  }

  @override
  Future<Result<DashboardStats>> dashboard() async => _answer(
    DashboardStats.fromJson(const {
      'active_centers': 3,
      'suspended_centers': 1,
      'students': 1234,
      'new_students': 56,
      'new_students_last_month': 78,
      'active_subscriptions': 910,
      'teachers': 11,
    }),
  );

  @override
  Future<Result<List<CenterRow>>> centers({
    String search = '',
    CenterRow? after,
  }) async {
    calls.add('centers:$search:${after?.id}');
    final from = after == null ? 0 : int.parse(after.id) + 1;
    return _answer([
      for (
        var i = from;
        i < centerCount && i < from + AdminRepository.pageSize;
        i++
      )
        CenterRow.fromJson({
          'id': '$i',
          'code': 'code$i',
          'name': 'سنتر $i',
          'status': 'active',
          'students_count': i,
          'billing': i == 0 ? null : billingJson(due: i == 1 ? 551500 : 0),
        }),
    ]);
  }

  @override
  Future<Result<CenterDetails>> center(String id) async => _answer(
    CenterDetails.fromJson({
      'id': id,
      'code': 'nour1',
      'name': 'سنتر النور',
      'status': suspended ? 'suspended' : 'active',
      'members': [
        {
          'user_id': 'owner-1',
          'role': 'center_owner',
          'username': 'nour.owner',
          'name': 'صاحب النور',
          'disabled': false,
        },
      ],
      'students': 40,
      'active_subscriptions': 90,
      'collected_this_month': 1234500,
      'whatsapp': whatsappOn,
      'plan': null,
    }),
  );

  @override
  Future<Result<CreatedCenter>> createCenter({
    required String name,
    required String ownerName,
    required String ownerUsername,
    String? code,
  }) async {
    final result = _answer(
      CreatedCenter(
        id: 'c9',
        credentials: NewCredentials(
          login: ownerUsername,
          password: 'temp-pass-9',
          centerCode: code ?? '123456',
        ),
      ),
    );
    if (result is Ok) calls.add('create:$name:$ownerName:$ownerUsername:$code');
    return result;
  }

  @override
  Future<Result<void>> renameCenter(String id, String name) =>
      _change('rename:$id:$name');

  @override
  Future<Result<void>> setCenterSuspended(
    String id, {
    required bool suspended,
  }) async {
    final result = await _change('suspend:$id:$suspended');
    if (result is Ok) this.suspended = suspended;
    return result;
  }

  @override
  Future<Result<void>> setCenterPlan(
    String centerId, {
    required String planId,
    required int discountBp,
  }) => _change('plan:$centerId:$planId:$discountBp');

  @override
  Future<Result<List<StudentRow>>> students(
    String centerId, {
    String search = '',
    StudentRow? after,
  }) async => _answer([
    StudentRow.fromJson(const {
      'id': 's1',
      'student_number': 1000000001,
      'full_name': 'طالب تجريبي',
      'grade': null,
      'phone': null,
      'activated': true,
      'disabled': false,
    }),
  ]);

  @override
  Future<Result<StudentDetails>> student(String id) async => _answer(
    StudentDetails.fromJson(const {
      'id': 's1',
      'student_number': 1000000001,
      'full_name': 'طالب تجريبي',
      'grade': 'ثالثة ثانوي',
      'phone': null,
      'user_id': 'u-s1',
      'disabled': false,
      'due_piasters': 5000,
      'guardians': [
        {'name': 'ولي أمر', 'phone': '00000000000', 'relation': 'father'},
      ],
      'subjects': [
        {'name': 'كيميا', 'teacher': null},
      ],
      'payments': [
        {
          'receipt_number': 'R-1',
          'kind': 'payment',
          'amount_piasters': 10000,
          'business_date': '2026-12-01',
        },
      ],
      'attendance': [
        {
          'business_date': '2026-12-02',
          'status': 'present',
          'subject': 'كيميا',
        },
      ],
      'exams': [
        {
          'title': 'امتحان 1',
          'held_on': '2026-12-03',
          'score': null,
          'max_score': 20,
        },
      ],
    }),
  );

  @override
  Future<Result<List<TeacherRow>>> teachers({
    String search = '',
    TeacherRow? after,
  }) async => _answer([
    TeacherRow.fromJson(const {
      'user_id': 't1',
      'teacher_code': 'T1',
      'full_name': 'مدرس تجريبي',
      'phone': '00000000000',
      'username': 'teacher.one',
      'disabled': false,
      'centers': ['سنتر النور'],
    }),
  ]);

  @override
  Future<Result<String>> resetPassword(String userId) async {
    final result = _answer('temp-pass-7');
    if (result is Ok) calls.add('reset:$userId');
    return result;
  }

  @override
  Future<Result<void>> setAccountDisabled(
    String userId, {
    required bool disabled,
  }) => _change('disable:$userId:$disabled');

  @override
  Future<Result<List<PlatformPlan>>> plans() async => _answer(planList);

  @override
  Future<Result<void>> savePlan({
    required String name,
    required List<PlanTier> tiers,
    required Money whatsapp,
    required Money aiCall,
    String? id,
  }) => _change(
    'savePlan:$id:$name:'
    '${tiers.map((t) => '${t.above}=${t.unit.piasters}').join(',')}:'
    '${whatsapp.piasters}:${aiCall.piasters}',
  );

  @override
  Future<Result<void>> archivePlan(String id) => _change('archive:$id');

  @override
  Future<Result<List<AuditEntry>>> audit({
    bool securityOnly = false,
    String? centerId,
    AuditEntry? after,
  }) async {
    calls.add('audit:$securityOnly:$centerId');
    return _answer([
      AuditEntry.fromJson(const {
        'id': 1,
        'created_at': '2026-12-01T10:00:00Z',
        'center_name': null,
        'actor_name': 'مدير',
        'action': 'center.create',
      }),
    ]);
  }

  int invoicePaid = 500000;
  bool paymentUndone = false;

  @override
  Future<Result<PlatformRevenue>> billing() async => _answer(
    PlatformRevenue.fromJson({
      'terms': {'issue_day': 5, 'due_days': 10, 'grace_days': 14},
      'unpaid_piasters': 900000,
      'overdue_piasters': 551500,
      'overdue_centers': 1,
      'no_plan': 2,
      'to_lock': [
        {
          'id': 'c1',
          'name': 'سنتر النور',
          'due_piasters': 551500,
          'due_on': '2026-11-15',
        },
      ],
      'months': [
        for (var m = 1; m <= 12; m++)
          {
            'month': '2026-${'$m'.padLeft(2, '0')}-01',
            'billed_piasters': m == 12 ? 0 : m * 100000,
            'collected_piasters': m * 90000,
            'subscriptions': m * 100,
          },
      ],
    }),
  );

  @override
  Future<Result<List<UsageRow>>> usage(String month, {UsageRow? after}) async {
    calls.add('usage:$month:${after?.id}');
    return _answer([
      UsageRow.fromJson(const {
        'id': 'c1',
        'name': 'سنتر النور',
        'plan': 'أساسية',
        'discount_bp': 1000,
        'subscriptions': 1200,
        'whatsapp_count': 100,
        'total_piasters': 1051500,
        'invoice_id': null,
      }),
      UsageRow.fromJson(const {
        'id': 'c2',
        'name': 'سنتر الأمل',
        'plan': null,
        'discount_bp': null,
        'subscriptions': 5,
        'whatsapp_count': null,
        'total_piasters': null,
        'invoice_id': null,
      }),
    ]);
  }

  @override
  Future<Result<List<InvoiceRow>>> invoices({
    InvoiceState? state,
    String? centerId,
    InvoiceRow? after,
  }) async {
    calls.add('invoices:${state?.name}:$centerId:${after?.number}');
    return _answer([
      InvoiceRow.fromJson(
        invoiceRowJson(
          'i1',
          '2026-11-01',
          'overdue',
          paid: invoicePaid,
          center: 'سنتر النور',
        ),
      ),
    ]);
  }

  @override
  Future<Result<Invoice>> invoice(String id) async => _answer(
    Invoice.fromJson(
      invoiceJson(
        state: invoicePaid == 1051500 ? 'paid' : 'overdue',
        paid: invoicePaid,
        undone: paymentUndone,
      ),
    ),
  );

  @override
  Future<Result<void>> payInvoice(
    String id,
    Money amount,
    PaymentMethod method, {
    required String requestId,
    String note = '',
  }) async {
    final result = await _change(
      'pay:$id:${amount.piasters}:${method.name}:$note',
    );
    if (result is Ok) invoicePaid += amount.piasters;
    return result;
  }

  @override
  Future<Result<void>> setBillingTerms(BillingTerms t) =>
      _change('terms:${t.issueDay}:${t.dueDays}:${t.graceDays}');

  @override
  Future<Result<void>> extendInvoice(String id, String dueOn, String reason) =>
      _change('extend:$id:$dueOn:$reason');

  @override
  Future<Result<void>> undoInvoicePayment(
    String paymentId,
    String reason,
  ) async {
    final result = await _change('undoPay:$paymentId:$reason');
    if (result is Ok) paymentUndone = true;
    return result;
  }
}
