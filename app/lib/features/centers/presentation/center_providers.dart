import 'package:centers_app/core/error/failure.dart';
import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/features/auth/domain/app_role.dart';
import 'package:centers_app/features/auth/domain/auth_status.dart';
import 'package:centers_app/features/auth/presentation/auth_providers.dart';
import 'package:centers_app/features/centers/domain/center_models.dart';
import 'package:centers_app/features/centers/domain/center_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

abstract final class CenterRoutes {
  static const settings = '/center/settings';
  static const export = '/center/export';
  static const staff = '/center/staff';
  static const subjects = '/center/subjects';
  static String subject(String id) => '$subjects/$id';
  static const packages = '/center/packages';
  static const teachers = '/center/teachers';
}

/// Overridden in `main_public.dart`, and in tests with a fake.
final centerRepositoryProvider = Provider<CenterRepository>(
  (ref) => throw UnimplementedError('Overridden in main_public'),
);

/// The signed-in owner's or staff member's center, from the token.
final centerIdProvider = Provider<String?>(
  (ref) => ref.watch(
    authStatusProvider.select((s) => s is SignedIn ? s.centerId : null),
  ),
);

final FutureProvider<Result<CenterAccess>> centerAccessProvider =
    FutureProvider.autoDispose((ref) {
      final who = ref.watch(
        authStatusProvider.select(
          (s) => s is SignedIn
              ? (user: s.userId, owner: s.role == AppRole.centerOwner)
              : null,
        ),
      );
      final centerId = ref.watch(centerIdProvider);
      if (who == null || centerId == null) {
        return Future.syncValue(const Err(UnauthorizedFailure()));
      }
      return ref
          .watch(centerRepositoryProvider)
          .access(centerId: centerId, userId: who.user, isOwner: who.owner);
    });

/// Hides what the user may not do. The server refuses it anyway.
bool canDo(WidgetRef ref, StaffPermission permission) =>
    switch (ref.watch(centerAccessProvider).value) {
      Ok(:final value) => value.can(permission),
      _ => false,
    };

bool isOwner(WidgetRef ref) =>
    ref.watch(
      authStatusProvider.select((s) => s is SignedIn ? s.role : null),
    ) ==
    AppRole.centerOwner;

final FutureProvider<Result<List<StaffMember>>> staffProvider =
    FutureProvider.autoDispose((ref) {
      final centerId = ref.watch(centerIdProvider);
      return centerId == null
          ? Future.syncValue(const Err(UnauthorizedFailure()))
          : ref.watch(centerRepositoryProvider).staff(centerId);
    });
