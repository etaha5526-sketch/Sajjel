import 'package:centers_app/core/json.dart';
import 'package:centers_app/features/catalog/domain/catalog_models.dart';

/// One line of a list. Teachers get the same fields and nothing more.
final class StudentRow {
  const new({
    required this.id,
    required this.number,
    required this.name,
    this.grade,
    this.activated = true,
  });

  new fromJson(Json j)
    : id = (j['id'] ?? j['student_id'])! as String,
      number = j['student_number']! as int,
      name = j['full_name']! as String,
      grade = j['grade'] as String?,
      activated = j['activated'] as bool? ?? true;

  final String id;
  final int number;
  final String name;
  final String? grade;
  final bool activated;
}

/// Values match the database enum `guardian_relation`.
enum GuardianRelation {
  father,
  mother,
  other;

  static GuardianRelation parse(Object? wire) =>
      values.firstWhere((r) => r.name == wire, orElse: () => other);
}

/// How a guardian agreed. Values match the database enum `consent_method`.
enum ConsentMethod {
  paper('paper'),
  verbal('verbal'),
  messageReply('message_reply');

  new(this.wire);

  final String wire;
}

/// What a guardian agreed to. Values match the enum `consent_channel`.
enum ConsentChannel {
  whatsapp('whatsapp'),
  aiCall('ai_call');

  new(this.wire);

  final String wire;
}

final class Guardian {
  new fromJson(Json j)
    : id = j['id']! as String,
      name = j['full_name']! as String,
      phone = j['phone']! as String,
      relation = GuardianRelation.parse(j['relation']),
      isPrimary = j['is_primary']! as bool,
      whatsapp = j['whatsapp']! as bool,
      aiCall = j['ai_call'] as bool? ?? false;

  final String id;
  final String name;
  final String phone;
  final GuardianRelation relation;
  final bool isPrimary;

  /// Agreed to WhatsApp messages on this number.
  final bool whatsapp;

  /// Agreed to automated calls on this number.
  final bool aiCall;

  bool agreed(ConsentChannel channel) => switch (channel) {
    ConsentChannel.whatsapp => whatsapp,
    ConsentChannel.aiCall => aiCall,
  };
}

final class Enrollment {
  new fromJson(Json j)
    : id = j['id']! as String,
      subjectId = j['subject_id']! as String,
      subject = [j['subject']! as String, ?j['grade'] as String?].join(' · '),
      groupId = j['group_id'] as String?,
      group = j['group'] as String?;

  final String id;
  final String subjectId;
  final String subject;
  final String? groupId;
  final String? group;
}

final class StudentDetails {
  new fromJson(Json j)
    : id = j['id']! as String,
      number = j['student_number']! as int,
      name = j['full_name']! as String,
      grade = j['grade'] as String?,
      phone = j['phone'] as String?,
      notes = j['notes'] as String?,
      activated = j['activated']! as bool,
      archived = j['archived']! as bool,
      aiCalls = j['ai_calls'] as bool? ?? false,
      guardians = jsonList(j['guardians'], Guardian.fromJson),
      enrollments = jsonList(j['enrollments'], Enrollment.fromJson);

  final String id;
  final int number;
  final String name;
  final String? grade;
  final String? phone;
  final String? notes;
  final bool activated;
  final bool archived;

  /// The automated-calls add-on is on. Until then its consent is not shown.
  final bool aiCalls;
  final List<Guardian> guardians;
  final List<Enrollment> enrollments;
}

/// What is typed about a student. Empty texts are sent as null.
typedef StudentInput = ({
  String name,
  String? grade,
  String? phone,
  String? notes,
});

typedef GuardianInput = ({
  String name,
  String phone,
  GuardianRelation relation,
  bool isPrimary,
});

typedef SubjectChoice = ({String subjectId, String? groupId});

/// What a printed card shows.
final class StudentCard {
  const new({
    required this.number,
    required this.name,
    required this.token,
    this.grade,
    this.activationCode,
  });

  new fromJson(Json j)
    : number = j['student_number']! as int,
      name = j['full_name']! as String,
      token = j['qr_token']! as String,
      grade = j['grade'] as String?,
      activationCode = j['activation_code'] as String?;

  final int number;
  final String name;
  final String token;
  final String? grade;

  /// Known only at the moment it is made.
  final String? activationCode;

  String get qr => '$qrPrefix$token';

  static const qrPrefix = 'CP1.';
}

/// Which cards to print.
final class CardFilter {
  const new({
    this.from,
    this.to,
    this.subjectId,
    this.notActivatedOnly = false,
    this.newCodes = true,
  });

  final int? from;
  final int? to;
  final String? subjectId;
  final bool notActivatedOnly;

  /// A student who has not activated gets a new code; his old one stops.
  final bool newCodes;
}

/// The student's own first screen.
final class StudentHomeData {
  new fromJson(Json j)
    : centerName = j['center_name']! as String,
      centerCode = j['center_code']! as String,
      card = StudentCard.fromJson(j),
      subjects = jsonList(
        j['subjects'],
        (s) => (
          name: [s['name']! as String, ?s['grade'] as String?].join(' · '),
          teacher: s['teacher'] as String?,
          group: s['group'] as String?,
          slots: jsonList(s['slots'], ScheduleSlot.fromJson)
            ..sort(ScheduleSlot.byWeek),
        ),
      ),
      nextSessions = jsonList(
        j['next_sessions'],
        (s) => (
          subject: s['subject']! as String,
          startsAt: DateTime.parse(s['starts_at']! as String),
        ),
      ),
      subscriptions = jsonList(
        j['subscriptions'],
        (s) => (
          title: s['title']! as String,
          endsOn: s['ends_on']! as String,
          sessionsLeft: s['sessions_left'] as int?,
          ending: s['ending'] == true,
        ),
      ),
      present = (j['attendance'] as Json?)?['present'] as int? ?? 0,
      absent = (j['attendance'] as Json?)?['absent'] as int? ?? 0,
      grades = jsonList(
        j['grades'],
        (g) => (
          title: g['title']! as String,
          subject: g['subject']! as String,
          score: g['score'] as num?,
          max: g['max_score']! as num,
          rank: g['rank'] as int?,
          tied: g['tied'] == true,
        ),
      ),
      saved = savedAt(j);

  final String centerName;
  final String centerCode;
  final StudentCard card;
  final List<
    ({String name, String? teacher, String? group, List<ScheduleSlot> slots})
  >
  subjects;

  /// At most three, within a week.
  final List<({String subject, DateTime startsAt})> nextSessions;
  final List<({String title, String endsOn, int? sessionsLeft, bool ending})>
  subscriptions;

  /// Attendance of this month.
  final int present;
  final int absent;

  /// The last three published.
  final List<
    ({String title, String subject, num? score, num max, int? rank, bool tied})
  >
  grades;

  /// Set when this is the answer kept on the phone.
  final DateTime? saved;
}
