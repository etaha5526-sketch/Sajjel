import 'package:centers_app/core/json.dart';

/// What the owner can allow a staff member to do. Values match the database
/// enum `staff_permission`; the server enforces them.
enum StaffPermission {
  studentsRead('students.read'),
  studentsWrite('students.write'),
  attendanceRecord('attendance.record'),
  attendanceEdit('attendance.edit'),
  catalogManage('catalog.manage'),
  teachersInvite('teachers.invite'),
  paymentsCollect('payments.collect'),
  paymentsVoid('payments.void'),
  receiptsPrint('receipts.print'),
  accountingView('accounting.view'),
  examsManage('exams.manage'),
  cashboxManage('cashbox.manage'),
  guardiansManage('guardians.manage'),
  reportsView('reports.view');

  new(this.wire);

  final String wire;

  /// Ignores keys this version does not know.
  static Set<StaffPermission> parseAll(Iterable<Object?> wires) => {
    for (final p in values)
      if (wires.contains(p.wire)) p,
  };
}

/// The signed-in user's center and what he may do there.
final class CenterAccess {
  const new({
    required this.settings,
    required this.isOwner,
    this.permissions = const {},
  });

  final CenterSettings settings;
  final bool isOwner;
  final Set<StaffPermission> permissions;

  bool can(StaffPermission p) => isOwner || permissions.contains(p);
}

final class CenterSettings {
  const new({
    required this.name,
    required this.code,
    required this.requireActivationCode,
    required this.teachersRecordAttendance,
    required this.absenceConsumesSession,
    required this.endingAlertSessions,
    required this.endingAlertDays,
    required this.reportWeekday,
    required this.reportTime,
  });

  new fromJson(Json j)
    : name = j['name']! as String,
      code = j['code']! as String,
      requireActivationCode = j['require_activation_code']! as bool,
      teachersRecordAttendance = j['teachers_can_record_attendance']! as bool,
      absenceConsumesSession = j['absence_consumes_session']! as bool,
      endingAlertSessions = j['ending_alert_sessions']! as int,
      endingAlertDays = j['ending_alert_days']! as int,
      reportWeekday = j['guardian_report_weekday']! as int,
      reportTime = j['guardian_report_time']! as String;

  static const columns =
      'name, code, require_activation_code, teachers_can_record_attendance, '
      'absence_consumes_session, ending_alert_sessions, ending_alert_days, '
      'guardian_report_weekday, guardian_report_time';

  final String name;

  /// Chosen when the center was created; students sign in with it.
  final String code;
  final bool requireActivationCode;
  final bool teachersRecordAttendance;
  final bool absenceConsumesSession;
  final int endingAlertSessions;
  final int endingAlertDays;

  /// 0 is Sunday.
  final int reportWeekday;

  /// `HH:mm`, center time.
  final String reportTime;

  Json toJson() => {
    'name': name,
    'require_activation_code': requireActivationCode,
    'teachers_can_record_attendance': teachersRecordAttendance,
    'absence_consumes_session': absenceConsumesSession,
    'ending_alert_sessions': endingAlertSessions,
    'ending_alert_days': endingAlertDays,
    'guardian_report_weekday': reportWeekday,
    'guardian_report_time': reportTime,
  };
}

final class StaffMember {
  const new({
    required this.userId,
    required this.name,
    required this.username,
    required this.disabled,
    required this.permissions,
  });

  final String userId;
  final String name;
  final String username;
  final bool disabled;
  final Set<StaffPermission> permissions;
}
