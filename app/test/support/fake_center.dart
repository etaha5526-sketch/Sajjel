import 'package:centers_app/core/credentials.dart';
import 'package:centers_app/core/error/failure.dart';
import 'package:centers_app/core/json.dart';
import 'package:centers_app/core/money/money.dart';
import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/features/catalog/domain/catalog_models.dart';
import 'package:centers_app/features/catalog/domain/catalog_repository.dart';
import 'package:centers_app/features/centers/domain/center_export.dart';
import 'package:centers_app/features/centers/domain/center_models.dart';
import 'package:centers_app/features/centers/domain/center_repository.dart';
import 'package:centers_app/features/teachers/domain/teacher_models.dart';
import 'package:centers_app/features/teachers/domain/teacher_repository.dart';

/// One center in memory behind the three public repositories. Records every
/// change in [calls].
class FakeCenter
    implements CenterRepository, CatalogRepository, TeacherRepository {
  final calls = <String>[];

  /// The next change fails with this instead.
  Failure? failNext;
  Set<StaffPermission> myPermissions = {};
  CenterSettings settings = CenterSettings.fromJson(const {
    'name': 'سنتر النور',
    'code': 'nour1',
    'require_activation_code': true,
    'teachers_can_record_attendance': false,
    'absence_consumes_session': false,
    'ending_alert_sessions': 2,
    'ending_alert_days': 3,
    'guardian_report_weekday': 4,
    'guardian_report_time': '18:00:00',
  });
  List<StaffMember> members = const [
    StaffMember(
      userId: 's1',
      name: 'منى',
      username: 'mona.staff',
      disabled: false,
      permissions: {StaffPermission.studentsRead},
    ),
  ];
  List<Json> subjectRows = [
    {
      'id': 'sub1',
      'name': 'فيزياء',
      'grade': 'تالتة ثانوي',
      'teacher_user_id': 't1',
      'subject_prices': [
        {'id': 'pr1', 'model': 'monthly', 'amount_piasters': 30000},
      ],
      'subject_groups': [
        {'id': 'g1', 'name': 'مجموعة السبت'},
      ],
      'schedule_slots': [
        {
          'id': 'sl1',
          'group_id': 'g1',
          'weekday': 6,
          'starts_at': '16:00:00',
          'duration_minutes': 120,
        },
      ],
    },
    {'id': 'sub2', 'name': 'كيمياء'},
  ];
  bool teacherBusy = false;
  String? knownTeacher = 'أستاذ أحمد';
  InviteOutcome inviteOutcome = InviteOutcome.invited;
  List<TeacherInvitation> invitationList = [];
  List<Agreement> agreementList = [];
  TeacherOverview teacherOverview = const TeacherOverview(
    centers: [],
    invitations: [],
    changedShares: {},
  );

  Future<Result<T>> _change<T>(String call, T value) {
    final failure = failNext;
    failNext = null;
    if (failure != null) return Future.syncValue(Err(failure));
    calls.add(call);
    return Future.syncValue(Ok(value));
  }

  Future<Result<T>> _read<T>(T value) => Future.syncValue(Ok(value));

  @override
  Future<Result<CenterAccess>> access({
    required String centerId,
    required String userId,
    required bool isOwner,
  }) => _read(
    CenterAccess(
      settings: settings,
      isOwner: isOwner,
      permissions: myPermissions,
    ),
  );

  @override
  Future<Result<void>> saveSettings(String centerId, CenterSettings settings) =>
      _change('settings:$centerId:${settings.toJson()}', null);

  /// Pages of the center's copy by "part/after"; a missing one is empty.
  Map<String, ExportPage> exportPages = {};

  @override
  Future<Result<ExportPage>> exportPage(ExportPart part, {String? after}) {
    final key = after == null ? part.name : '${part.name}/$after';
    return _change('export:$key', exportPages[key] ?? (rows: [], next: null));
  }

  @override
  Future<Result<List<StaffMember>>> staff(String centerId) => _read(members);

  @override
  Future<Result<NewCredentials>> createStaff({
    required String name,
    required String username,
    required Set<StaffPermission> permissions,
  }) => _change(
    'staff:$name:$username:${permissions.map((p) => p.wire).join(',')}',
    NewCredentials(login: username, password: 'temp-pass-5'),
  );

  @override
  Future<Result<void>> setPermissions(
    String userId,
    Set<StaffPermission> permissions,
  ) => _change(
    'permissions:$userId:${permissions.map((p) => p.wire).join(',')}',
    null,
  );

  @override
  Future<Result<String>> resetPassword(String userId) =>
      _change('reset:$userId', 'temp-pass-6');

  @override
  Future<Result<void>> setStaffDisabled(
    String userId, {
    required bool disabled,
  }) => _change('disabled:$userId:$disabled', null);

  @override
  Future<Result<List<Subject>>> subjects() =>
      _read([for (final row in subjectRows) Subject.fromJson(row)]);

  @override
  Future<Result<Subject>> subject(String id) async {
    for (final row in subjectRows) {
      if (row['id'] == id) return Ok(Subject.fromJson(row));
    }
    return const Err(NotFoundFailure());
  }

  @override
  Future<Result<List<TeacherOption>>> teachers() =>
      _read(const [(id: 't1', name: 'أستاذ أحمد')]);

  @override
  Future<Result<String>> saveSubject({
    required String name,
    String? grade,
    String? teacherId,
    String? id,
  }) => _change('subject:$name:$grade:$teacherId:$id', id ?? 'sub1');

  @override
  Future<Result<void>> archiveSubject(String id) =>
      _change('archiveSubject:$id', null);

  @override
  Future<Result<void>> setPrice(String subjectId, SubjectPrice p) => _change(
    'price:$subjectId:${p.model.wire}:${p.amount.piasters}:'
    '${p.sessions}:${p.validityDays}',
    null,
  );

  @override
  Future<Result<void>> removePrice(String subjectId, SubjectPrice p) =>
      _change('removePrice:$subjectId:${p.model.wire}', null);

  @override
  Future<Result<void>> saveGroup(String subjectId, String name, {String? id}) =>
      _change('group:$subjectId:$name:$id', null);

  @override
  Future<Result<void>> archiveGroup(String id) =>
      _change('archiveGroup:$id', null);

  @override
  Future<Result<bool>> addSlot(
    String subjectId, {
    required int weekday,
    required String startsAt,
    required int minutes,
    String? groupId,
  }) => _change(
    'slot:$subjectId:$weekday:$startsAt:$minutes:$groupId',
    teacherBusy,
  );

  @override
  Future<Result<void>> removeSlot(String id) => _change('removeSlot:$id', null);

  @override
  Future<Result<List<Package>>> packages() => _read([
    Package.fromJson(const {
      'id': 'p1',
      'name': 'علمي',
      'package_versions': [
        {
          'id': 'pv1',
          'price_piasters': 50000,
          'validity_days': 30,
          'package_subjects': [
            {'subject_id': 'sub1', 'share_bp': 6000},
            {'subject_id': 'sub2', 'share_bp': 4000},
          ],
        },
      ],
    }),
  ]);

  @override
  Future<Result<void>> savePackage({
    required String name,
    required Money price,
    required int validityDays,
    required List<PackageItem> items,
    String? id,
  }) => _change(
    'package:$name:${price.piasters}:$validityDays:'
    '${[for (final i in items) '${i.subjectId}=${i.shareBp}'].join(',')}:$id',
    null,
  );

  @override
  Future<Result<void>> archivePackage(String id) =>
      _change('archivePackage:$id', null);

  @override
  Future<Result<List<TeacherInvitation>>> invitations(String centerId) =>
      _read(invitationList);

  @override
  Future<Result<List<Agreement>>> agreements(String centerId) =>
      _read(agreementList);

  @override
  Future<Result<String?>> lookup(String code) =>
      _change('lookup:$code', knownTeacher);

  @override
  Future<Result<InviteOutcome>> invite(String code, {int? shareBp}) =>
      _change('invite:$code:$shareBp', inviteOutcome);

  @override
  Future<Result<void>> cancelInvitation(String id) =>
      _change('cancelInvitation:$id', null);

  @override
  Future<Result<void>> setShare(
    String teacherId,
    int? shareBp, {
    String? subjectId,
    String? from,
  }) => _change('share:$teacherId:$shareBp:$subjectId', null);

  @override
  Future<Result<void>> removeTeacher(String teacherId) =>
      _change('removeTeacher:$teacherId', null);

  @override
  Future<Result<TeacherOverview>> overview(String teacherId) =>
      _read(teacherOverview);

  @override
  Future<Result<void>> respond(String invitationId, {required bool accept}) =>
      _change('respond:$invitationId:$accept', null);

  @override
  Future<Result<void>> markNoticesRead(int upToId) =>
      _change('read:$upToId', null);
}
