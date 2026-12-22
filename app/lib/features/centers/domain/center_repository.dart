import 'package:centers_app/core/credentials.dart';
import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/features/centers/domain/center_models.dart';

/// The owner's and staff's own center: settings and staff accounts.
abstract interface class CenterRepository {
  Future<Result<CenterAccess>> access({
    required String centerId,
    required String userId,
    required bool isOwner,
  });
  Future<Result<void>> saveSettings(String centerId, CenterSettings settings);

  Future<Result<List<StaffMember>>> staff(String centerId);

  /// The generated password is returned once.
  Future<Result<NewCredentials>> createStaff({
    required String name,
    required String username,
    required Set<StaffPermission> permissions,
  });
  Future<Result<void>> setPermissions(
    String userId,
    Set<StaffPermission> permissions,
  );
  Future<Result<String>> resetPassword(String userId);
  Future<Result<void>> setStaffDisabled(
    String userId, {
    required bool disabled,
  });
}
