import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/features/teachers/domain/teacher_models.dart';

abstract interface class TeacherRepository {
  // The center's side.
  Future<Result<List<TeacherInvitation>>> invitations(String centerId);

  /// Newest first; empty for staff, who may not see shares.
  Future<Result<List<Agreement>>> agreements(String centerId);

  /// The name behind a Teacher ID, to confirm before inviting; null if none.
  Future<Result<String?>> lookup(String code);
  Future<Result<InviteOutcome>> invite(String code, {int? shareBp});
  Future<Result<void>> cancelInvitation(String id);

  /// A null [shareBp] with a [subjectId] goes back to the general share.
  Future<Result<void>> setShare(
    String teacherId,
    int? shareBp, {
    String? subjectId,
    String? from,
  });
  Future<Result<void>> removeTeacher(String teacherId);

  // The teacher's own side.
  Future<Result<TeacherOverview>> overview(String teacherId);
  Future<Result<void>> respond(String invitationId, {required bool accept});
  Future<Result<void>> markNoticesRead(int upToId);
}
