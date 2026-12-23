import 'package:centers_app/core/credentials.dart';
import 'package:centers_app/core/json.dart';
import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/core/supabase/supabase_gateway.dart';
import 'package:centers_app/features/centers/domain/center_export.dart';
import 'package:centers_app/features/centers/domain/center_models.dart';
import 'package:centers_app/features/centers/domain/center_repository.dart';

class SupabaseCenterRepository implements CenterRepository {
  const new(this._gateway, {this.onRecorder});

  final SupabaseGateway _gateway;

  /// Told the center whose attendance the user may record.
  final void Function(String centerId)? onRecorder;

  @override
  Future<Result<CenterAccess>> access({
    required String centerId,
    required String userId,
    required bool isOwner,
  }) => _gateway.cached(
    'access',
    () async {
      final center = _gateway.client
          .from('centers')
          .select(CenterSettings.columns)
          .eq('id', centerId)
          .single();
      // Row-level security returns only his own permissions to a staff member.
      final permissions = isOwner
          ? Future.syncValue(const <Json>[])
          : _gateway.client
                .from('staff_permissions')
                .select('permission')
                .eq('user_id', userId)
                .then((rows) => rows);
      final (centerRow, permissionRows) = await (
        center.then((row) => row),
        permissions,
      ).wait;
      return {
        'center': centerRow,
        'permissions': [for (final row in permissionRows) row['permission']],
      };
    },
    (json) {
      final access = CenterAccess(
        settings: CenterSettings.fromJson(json['center']! as Json),
        isOwner: isOwner,
        permissions: StaffPermission.parseAll(json['permissions']! as List),
      );
      if (access.can(StaffPermission.attendanceRecord)) {
        onRecorder?.call(centerId);
      }
      return access;
    },
  );

  @override
  Future<Result<void>> saveSettings(String centerId, CenterSettings settings) =>
      _gateway.guard(() async {
        // single() turns "no row changed" into an error.
        await _gateway.client
            .from('centers')
            .update(settings.toJson())
            .eq('id', centerId)
            .select('id')
            .single();
      });

  @override
  Future<Result<ExportPage>> exportPage(ExportPart part, {String? after}) =>
      _gateway.rpc(
        'export_center_data',
        params: {'p_part': part.name, 'p_after': after},
        parse: (data) {
          final page = data! as Json;
          return (
            rows: [for (final row in page['rows']! as List) row as List],
            next: page['next'] as String?,
          );
        },
      );

  @override
  Future<Result<List<StaffMember>>> staff(String centerId) =>
      _gateway.guard(() async {
        final members = await _gateway.client
            .from('center_members')
            .select('user_id')
            .eq('center_id', centerId)
            .eq('role', 'center_staff')
            .isFilter('deleted_at', null)
            .limit(200);
        final ids = [for (final m in members) m['user_id'] as String];
        if (ids.isEmpty) return const [];
        final (accounts, permissions) = await (
          _gateway.client
              .from('accounts')
              .select('user_id, username, display_name, disabled_at')
              .inFilter('user_id', ids)
              .order('display_name', ascending: true),
          _gateway.client
              .from('staff_permissions')
              .select('user_id, permission')
              .eq('center_id', centerId),
        ).wait;
        return [
          for (final a in accounts)
            StaffMember(
              userId: a['user_id'] as String,
              name: a['display_name'] as String,
              username: a['username'] as String? ?? '',
              disabled: a['disabled_at'] != null,
              permissions: StaffPermission.parseAll([
                for (final p in permissions)
                  if (p['user_id'] == a['user_id']) p['permission'],
              ]),
            ),
        ];
      });

  @override
  Future<Result<NewCredentials>> createStaff({
    required String name,
    required String username,
    required Set<StaffPermission> permissions,
  }) async {
    final res = await _gateway.invoke('owner-create-staff', {
      'display_name': name,
      'username': username,
      'permissions': [for (final p in permissions) p.wire],
    });
    return switch (res) {
      Err(:final failure) => Err(failure),
      Ok(:final value) => Ok(
        NewCredentials(
          login: value['username']! as String,
          password: value['password']! as String,
        ),
      ),
    };
  }

  @override
  Future<Result<void>> setPermissions(
    String userId,
    Set<StaffPermission> permissions,
  ) => _gateway.rpc(
    'set_staff_permissions',
    params: {
      'p_user_id': userId,
      'p_permissions': [for (final p in permissions) p.wire],
    },
    parse: (_) {},
  );

  @override
  Future<Result<String>> resetPassword(String userId) =>
      _gateway.resetPassword(userId);

  @override
  Future<Result<void>> setStaffDisabled(
    String userId, {
    required bool disabled,
  }) => _gateway.rpc(
    'set_staff_disabled',
    params: {'p_user_id': userId, 'p_disabled': disabled},
    parse: (_) {},
  );
}
