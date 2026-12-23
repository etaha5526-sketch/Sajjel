import 'package:centers_app/core/credentials.dart';
import 'package:centers_app/core/json.dart';
import 'package:centers_app/core/money/money.dart';
import 'package:centers_app/features/auth/domain/app_role.dart';

export 'package:centers_app/core/credentials.dart';
export 'package:centers_app/core/json.dart';

final class DashboardStats {
  new fromJson(Json j)
    : activeCenters = j['active_centers']! as int,
      suspendedCenters = j['suspended_centers']! as int,
      students = j['students']! as int,
      newStudents = j['new_students']! as int,
      newStudentsLastMonth = j['new_students_last_month']! as int,
      activeSubscriptions = j['active_subscriptions']! as int,
      teachers = j['teachers']! as int;

  final int activeCenters;
  final int suspendedCenters;
  final int students;
  final int newStudents;
  final int newStudentsLastMonth;
  final int activeSubscriptions;
  final int teachers;
}

final class CenterRow {
  new fromJson(Json j)
    : id = j['id']! as String,
      code = j['code']! as String,
      name = j['name']! as String,
      suspended = j['status'] == 'suspended',
      students = j['students_count']! as int,
      billing = CenterBilling.parse(j['billing']);

  final String id;
  final String code;
  final String name;
  final bool suspended;
  final int students;

  /// Null while the center has no plan.
  final CenterBilling? billing;
}

/// A center's bill in short: since when, and what comes next.
final class CenterBilling {
  new _fromJson(Json j)
    : since = j['since']! as String,
      plan = j['plan'] as String? ?? '',
      month = j['month']! as String,
      monthEnds = j['month_ends']! as String,
      invoiceOn = j['invoice_on']! as String,
      due = Money.fromPiasters(j['due_piasters']! as int),
      dueOn = j['due_on'] as String?,
      overdue = j['overdue']! as bool;

  static CenterBilling? parse(Object? value) =>
      value is Json ? CenterBilling._fromJson(value) : null;

  /// The first month it pays for.
  final String since;
  final String plan;

  /// The first month without an invoice, usually the running one.
  final String month;
  final String monthEnds;
  final String invoiceOn;
  final Money due;
  final String? dueOn;
  final bool overdue;
}

enum MemberRole {
  owner,
  staff,
  teacher;

  static MemberRole parse(Object? value) => switch (value) {
    'center_owner' => MemberRole.owner,
    'teacher' => MemberRole.teacher,
    _ => MemberRole.staff,
  };
}

final class CenterMember {
  new fromJson(Json j)
    : userId = j['user_id']! as String,
      role = MemberRole.parse(j['role']),
      username = j['username'] as String? ?? '',
      name = j['name']! as String,
      disabled = j['disabled']! as bool;

  final String userId;
  final MemberRole role;
  final String username;
  final String name;
  final bool disabled;
}

final class CenterDetails {
  new fromJson(Json j)
    : id = j['id']! as String,
      code = j['code']! as String,
      name = j['name']! as String,
      suspended = j['status'] == 'suspended',
      members = jsonList(j['members'], CenterMember.fromJson),
      students = j['students']! as int,
      activeSubscriptions = j['active_subscriptions']! as int,
      collectedThisMonth = Money.fromPiasters(
        j['collected_this_month']! as int,
      ),
      billing = CenterBilling.parse(j['billing']),
      whatsapp = j['whatsapp'] as bool? ?? false,
      planId = (j['plan'] as Json?)?['plan_id'] as String?,
      planName = (j['plan'] as Json?)?['name'] as String?,
      discountBp = (j['plan'] as Json?)?['discount_bp'] as int? ?? 0;

  final String id;
  final String code;
  final String name;
  final bool suspended;
  final List<CenterMember> members;
  final int students;
  final int activeSubscriptions;
  final Money collectedThisMonth;

  final CenterBilling? billing;

  /// Has the WhatsApp add-on.
  final bool whatsapp;
  final String? planId;
  final String? planName;
  final int discountBp;
}

final class CreatedCenter {
  const new({required this.id, required this.credentials});

  final String id;
  final NewCredentials credentials;
}

final class StudentRow {
  new fromJson(Json j)
    : id = j['id']! as String,
      number = j['student_number']! as int,
      name = j['full_name']! as String,
      grade = j['grade'] as String?,
      phone = j['phone'] as String?,
      activated = j['activated']! as bool,
      disabled = j['disabled']! as bool;

  final String id;
  final int number;
  final String name;
  final String? grade;
  final String? phone;
  final bool activated;
  final bool disabled;
}

final class StudentDetails {
  new fromJson(Json j)
    : id = j['id']! as String,
      number = j['student_number']! as int,
      name = j['full_name']! as String,
      grade = j['grade'] as String?,
      phone = j['phone'] as String?,
      userId = j['user_id'] as String?,
      disabled = j['disabled']! as bool,
      due = Money.fromPiasters(j['due_piasters']! as int),
      guardians = jsonList(
        j['guardians'],
        (g) => (name: g['name']! as String, phone: g['phone']! as String),
      ),
      subjects = jsonList(
        j['subjects'],
        (s) => (name: s['name']! as String, teacher: s['teacher'] as String?),
      ),
      payments = jsonList(
        j['payments'],
        (p) => (
          receipt: p['receipt_number']! as String,
          kind: p['kind']! as String,
          amount: Money.fromPiasters(p['amount_piasters']! as int),
          date: p['business_date']! as String,
        ),
      ),
      attendance = jsonList(
        j['attendance'],
        (a) => (
          date: a['business_date']! as String,
          status: a['status']! as String,
          subject: a['subject']! as String,
        ),
      ),
      exams = jsonList(
        j['exams'],
        (e) => (
          title: e['title']! as String,
          date: e['held_on']! as String,
          score: e['score'] as num?,
          maxScore: e['max_score']! as num,
        ),
      );

  final String id;
  final int number;
  final String name;
  final String? grade;
  final String? phone;

  /// Null until the student activates his account.
  final String? userId;
  final bool disabled;
  final Money due;
  final List<({String name, String phone})> guardians;
  final List<({String name, String? teacher})> subjects;
  final List<({String receipt, String kind, Money amount, String date})>
  payments;
  final List<({String date, String status, String subject})> attendance;
  final List<({String title, String date, num? score, num maxScore})> exams;
}

final class TeacherRow {
  new fromJson(Json j)
    : userId = j['user_id']! as String,
      code = j['teacher_code']! as String,
      name = j['full_name']! as String,
      phone = j['phone'] as String? ?? '',
      username = j['username'] as String? ?? '',
      disabled = j['disabled']! as bool,
      centers = [for (final c in j['centers'] as List? ?? const []) '$c'];

  final String userId;
  final String code;
  final String name;
  final String phone;
  final String username;
  final bool disabled;
  final List<String> centers;
}

/// `unit` is the price of each subscription after the first `above` ones.
typedef PlanTier = ({int above, Money unit});

final class PlatformPlan {
  new fromJson(Json j)
    : id = j['id']! as String,
      name = j['name']! as String,
      whatsapp = Money.fromPiasters(j['whatsapp_piasters']! as int),
      aiCall = Money.fromPiasters(j['ai_call_piasters']! as int),
      centers = j['centers']! as int,
      tiers = jsonList(
        j['tiers'],
        (t) => (
          above: t['above']! as int,
          unit: Money.fromPiasters(t['unit_piasters']! as int),
        ),
      );

  final String id;
  final String name;
  final Money whatsapp;
  final Money aiCall;
  final int centers;
  final List<PlanTier> tiers;
}

final class AuditEntry {
  new fromJson(Json j)
    : id = j['id']! as int,
      at = DateTime.parse(j['created_at']! as String),
      center = j['center_name'] as String?,
      actor = j['actor_name'] as String?,
      action = j['action']! as String;

  final int id;
  final DateTime at;
  final String? center;
  final String? actor;
  final String action;
}

final class JobProblem {
  new fromJson(Json j)
    : at = DateTime.parse(j['at']! as String),
      center = j['center_name']! as String,
      job = j['job']! as String,
      detail = j['detail']! as String;

  final DateTime at;
  final String center;
  final String job;

  /// Technical, in English.
  final String detail;
}

/// Somebody who asked for the account to be deleted.
final class DeletionRequest {
  new fromJson(Json j)
    : userId = j['user_id']! as String,
      at = DateTime.parse(j['requested_at']! as String),
      name = j['name']! as String,
      role = AppRole.tryParse(j['kind'] as String?),
      centers = j['centers'] as String?;

  final String userId;
  final DateTime at;
  final String name;
  final AppRole? role;
  final String? centers;
}

/// One of the texts registered at WhatsApp.
final class MessageTemplate {
  new fromJson(Json j)
    : id = j['id']! as String,
      name = j['name']! as String,
      body = j['body']! as String,
      approved = j['approved']! as bool;

  final String id;
  final String name;
  final String body;
  final bool approved;
}

/// A center with the add-on, and its messages this month.
final class WhatsappCenter {
  new fromJson(Json j)
    : id = j['id']! as String,
      name = j['name']! as String,
      sent = j['sent']! as int,
      failed = j['failed']! as int,
      cost = Money.fromPiasters(j['cost']! as int);

  final String id;
  final String name;
  final int sent;
  final int failed;
  final Money cost;
}

final class WhatsappOverview {
  new fromJson(Json j)
    : enabled = j['enabled']! as bool,
      connected = j['connected']! as bool,
      waiting = j['waiting']! as int,
      templates = jsonList(j['templates'], MessageTemplate.fromJson),
      centers = jsonList(j['centers'], WhatsappCenter.fromJson);

  final bool enabled;

  /// The database knows where to wake the sender.
  final bool connected;
  final int waiting;
  final List<MessageTemplate> templates;
  final List<WhatsappCenter> centers;
}

/// Billing over all centers.
typedef BillingTerms = ({int issueDay, int dueDays, int graceDays});

final class PlatformRevenue {
  new fromJson(Json j)
    : terms = switch (j['terms']! as Json) {
        final t => (
          issueDay: t['issue_day']! as int,
          dueDays: t['due_days']! as int,
          graceDays: t['grace_days']! as int,
        ),
      },
      unpaid = Money.fromPiasters(j['unpaid_piasters']! as int),
      overdue = Money.fromPiasters(j['overdue_piasters']! as int),
      overdueCenters = j['overdue_centers']! as int,
      withoutPlan = j['no_plan']! as int,
      toLock = jsonList(
        j['to_lock'],
        (c) => (
          id: c['id']! as String,
          name: c['name']! as String,
          due: Money.fromPiasters(c['due_piasters']! as int),
          dueOn: c['due_on']! as String,
        ),
      ),
      months = jsonList(
        j['months'],
        (m) => (
          month: m['month']! as String,
          billed: Money.fromPiasters(m['billed_piasters']! as int),
          collected: Money.fromPiasters(m['collected_piasters']! as int),
          count: m['subscriptions']! as int,
        ),
      );

  /// Dates of the invoices issued from now on.
  final BillingTerms terms;
  final Money unpaid;
  final Money overdue;
  final int overdueCenters;
  final int withoutPlan;

  /// Past the days of grace and still open.
  final List<({String id, String name, Money due, String dueOn})> toLock;

  /// Twelve months, the running one last.
  final List<({String month, Money billed, Money collected, int count})> months;

  Money get collectedThisMonth => months.last.collected;
  Money get billedLastMonth => months[months.length - 2].billed;
}

/// What one center used in a month.
final class UsageRow {
  new fromJson(Json j)
    : id = j['id']! as String,
      name = j['name']! as String,
      plan = j['plan'] as String?,
      discountBp = j['discount_bp'] as int? ?? 0,
      count = j['subscriptions']! as int,
      messages = j['whatsapp_count'] as int? ?? 0,
      total = switch (j['total_piasters']) {
        final int total => Money.fromPiasters(total),
        _ => null,
      },
      invoiceId = j['invoice_id'] as String?;

  final String id;
  final String name;
  final String? plan;
  final int discountBp;
  final int count;
  final int messages;

  /// Null without a plan.
  final Money? total;

  /// Null while the month is not billed.
  final String? invoiceId;
}
