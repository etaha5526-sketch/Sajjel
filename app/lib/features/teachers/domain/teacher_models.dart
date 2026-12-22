import 'package:centers_app/core/json.dart';
import 'package:centers_app/features/catalog/domain/catalog_models.dart';

enum InvitationStatus {
  pending,
  accepted,
  rejected,
  cancelled,
  expired;

  static InvitationStatus parse(Object? wire) =>
      values.firstWhere((s) => s.name == wire);
}

final class TeacherInvitation {
  new fromJson(Json j)
    : id = j['id']! as String,
      centerName = j['center_name']! as String,
      teacherName = j['teacher_name']! as String,
      status = InvitationStatus.parse(j['status']),
      expiresAt = DateTime.parse(j['expires_at']! as String),
      shareBp = switch (j['teacher_invitation_terms']) {
        final Json terms => terms['teacher_share_bp']! as int,
        [final Json terms, ...] => terms['teacher_share_bp']! as int,
        _ => null,
      };

  final String id;
  final String centerName;
  final String teacherName;
  final InvitationStatus status;
  final DateTime expiresAt;

  /// The teacher's proposed part of the revenue in basis points. Null when the
  /// center proposed none, or when this user may not see it.
  final int? shareBp;

  /// The hourly job may not have marked an old invitation yet.
  bool isOpen(DateTime now) =>
      status == InvitationStatus.pending && expiresAt.isAfter(now);
}

/// One version of a teacher's share, newest first in the lists here.
final class Agreement {
  new fromJson(Json j)
    : centerId = j['center_id']! as String,
      teacherId = j['teacher_user_id']! as String,
      subjectId = j['subject_id'] as String?,
      shareBp = j['teacher_share_bp'] as int?,
      effectiveFrom = j['effective_from']! as String;

  final String centerId;
  final String teacherId;

  /// Null is the general share.
  final String? subjectId;
  final int? shareBp;

  /// `yyyy-MM-dd`, center time.
  final String effectiveFrom;
}

/// The share in force on [today] (`yyyy-MM-dd`) for one subject, falling back
/// to the general share. [agreements] of one teacher in one center, ordered by
/// start date then version, newest first. The server decides what is paid;
/// this is for display.
int? shareOn(List<Agreement> agreements, String today, {String? subjectId}) {
  Agreement? find(String? subject) {
    for (final a in agreements) {
      if (a.subjectId == subject && a.effectiveFrom.compareTo(today) <= 0) {
        return a;
      }
    }
    return null;
  }

  return (subjectId == null ? null : find(subjectId)?.shareBp) ??
      find(null)?.shareBp;
}

enum InviteOutcome {
  invited('invited'),
  notFound('not_found'),
  alreadyMember('already_member'),
  alreadyInvited('already_invited'),
  rateLimited('rate_limited');

  new(this.wire);

  final String wire;

  static InviteOutcome parse(Object? wire) =>
      values.firstWhere((o) => o.wire == wire);
}

/// The teacher's own side.
final class TeacherCenter {
  const new({
    required this.id,
    required this.name,
    required this.subjects,
    required this.agreements,
  });

  final String id;
  final String name;
  final List<Subject> subjects;
  final List<Agreement> agreements;
}

final class TeacherOverview {
  const new({
    required this.centers,
    required this.invitations,
    required this.changedShares,
    this.lastNoticeId,
  });

  final List<TeacherCenter> centers;
  final List<TeacherInvitation> invitations;

  /// Centers whose terms changed since he last looked.
  final Set<String> changedShares;
  final int? lastNoticeId;
}
