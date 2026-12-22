import 'package:centers_app/core/json.dart';
import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/core/supabase/supabase_gateway.dart';
import 'package:centers_app/features/catalog/domain/catalog_models.dart';
import 'package:centers_app/features/teachers/domain/teacher_models.dart';
import 'package:centers_app/features/teachers/domain/teacher_repository.dart';

class SupabaseTeacherRepository implements TeacherRepository {
  const new(this._gateway, {this.onRecorder});

  final SupabaseGateway _gateway;

  /// Told each center where the teacher may have sessions to record.
  final void Function(String centerId)? onRecorder;

  static const _invitation =
      'id, center_name, teacher_name, status, expires_at, '
      'teacher_invitation_terms(teacher_share_bp)';
  static const _agreement =
      'center_id, teacher_user_id, subject_id, teacher_share_bp, '
      'effective_from';

  static void _nothing(Object? _) {}

  @override
  Future<Result<List<TeacherInvitation>>> invitations(String centerId) =>
      _gateway.guard(
        () async => [
          for (final row
              in await _gateway.client
                  .from('teacher_invitations')
                  .select(_invitation)
                  .eq('center_id', centerId)
                  .order('created_at')
                  .limit(100))
            TeacherInvitation.fromJson(row),
        ],
      );

  @override
  Future<Result<List<Agreement>>> agreements(String centerId) => _gateway.guard(
    () async => [
      for (final row
          in await _gateway.client
              .from('teacher_agreements')
              .select(_agreement)
              .eq('center_id', centerId)
              .order('effective_from')
              .order('version')
              .limit(1000))
        Agreement.fromJson(row),
    ],
  );

  @override
  Future<Result<String?>> lookup(String code) => _gateway.rpc(
    'lookup_teacher_by_code',
    params: {'p_code': code},
    parse: (data) => data as String?,
  );

  @override
  Future<Result<InviteOutcome>> invite(String code, {int? shareBp}) =>
      _gateway.rpc(
        'invite_teacher',
        params: {'p_teacher_code': code, 'p_teacher_share_bp': shareBp},
        parse: (data) =>
            InviteOutcome.parse(((data! as List).single as Json)['outcome']),
      );

  @override
  Future<Result<void>> cancelInvitation(String id) => _gateway.rpc(
    'cancel_teacher_invitation',
    params: {'p_invitation_id': id},
    parse: _nothing,
  );

  @override
  Future<Result<void>> setShare(
    String teacherId,
    int? shareBp, {
    String? subjectId,
    String? from,
  }) => _gateway.rpc(
    'set_teacher_agreement',
    params: {
      'p_teacher_user_id': teacherId,
      'p_teacher_share_bp': shareBp,
      'p_subject_id': subjectId,
      'p_effective_from': from,
    },
    parse: _nothing,
  );

  @override
  Future<Result<void>> removeTeacher(String teacherId) => _gateway.rpc(
    'remove_teacher',
    params: {'p_teacher_user_id': teacherId},
    parse: _nothing,
  );

  @override
  Future<Result<TeacherOverview>> overview(String teacherId) =>
      _gateway.cached('teaching', () async {
        final db = _gateway.client;
        final (centers, subjects, agreements, invitations, notices) = await (
          db
              .from('centers')
              .select('id, name')
              .order('name', ascending: true)
              .limit(100),
          db
              .from('subjects')
              .select(
                'id, center_id, name, grade, teacher_user_id, '
                'subject_groups(id, name), '
                'schedule_slots(id, group_id, weekday, starts_at, '
                'duration_minutes)',
              )
              .isFilter('deleted_at', null)
              .isFilter('subject_groups.deleted_at', null)
              .order('name', ascending: true)
              .limit(500),
          db
              .from('teacher_agreements')
              .select(_agreement)
              .eq('teacher_user_id', teacherId)
              .order('effective_from')
              .order('version')
              .limit(1000),
          db
              .from('teacher_invitations')
              .select(_invitation)
              .eq('teacher_user_id', teacherId)
              .eq('status', 'pending')
              .gt('expires_at', DateTime.now().toUtc().toIso8601String())
              .order('created_at')
              .limit(50),
          db
              .from('user_notifications')
              .select('id, center_id, kind')
              .eq('user_id', teacherId)
              .isFilter('read_at', null)
              .order('id')
              .limit(100),
        ).wait;
        return {
          'centers': centers,
          'subjects': subjects,
          'agreements': agreements,
          'invitations': invitations,
          'notices': notices,
        };
      }, _overview);

  TeacherOverview _overview(Json json) {
    final subjects = jsonList(json['subjects'], (s) => s);
    final notices = jsonList(json['notices'], (n) => n);
    final all = jsonList(json['agreements'], Agreement.fromJson);
    final centers = jsonList(
      json['centers'],
      (c) => TeacherCenter(
        id: c['id']! as String,
        name: c['name']! as String,
        subjects: [
          for (final s in subjects)
            if (s['center_id'] == c['id']) Subject.fromJson(s),
        ],
        agreements: [
          for (final a in all)
            if (a.centerId == c['id']) a,
        ],
      ),
    );
    for (final c in centers) {
      if (c.subjects.isNotEmpty) onRecorder?.call(c.id);
    }
    return TeacherOverview(
      centers: centers,
      invitations: jsonList(json['invitations'], TeacherInvitation.fromJson),
      changedShares: {
        for (final n in notices)
          if (n['kind'] == 'agreement_changed') n['center_id']! as String,
      },
      lastNoticeId: notices.isEmpty ? null : notices.first['id']! as int,
    );
  }

  @override
  Future<Result<void>> respond(String invitationId, {required bool accept}) =>
      _gateway.rpc(
        'respond_teacher_invitation',
        params: {'p_invitation_id': invitationId, 'p_accept': accept},
        parse: _nothing,
      );

  @override
  Future<Result<void>> markNoticesRead(int upToId) => _gateway.rpc(
    'mark_notifications_read',
    params: {'p_up_to_id': upToId},
    parse: _nothing,
  );
}
